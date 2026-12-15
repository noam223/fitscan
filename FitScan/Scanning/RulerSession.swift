import AVFoundation
import Foundation
import Observation
import UIKit
import simd

enum RulerPhase: Equatable {
    case idle
    case calibrating
    case measuring
    case failed(String)
}

/// Two-point ruler on LiDAR depth under the reticle: smooth cursor, place the previewed
/// candidate, micro-snap onto point A's surface (~2 cm) when B is on the same face.
@Observable
@MainActor
final class RulerSession {
    private(set) var phase: RulerPhase = .idle
    private(set) var pointA: SIMD3<Float>?
    private(set) var pointB: SIMD3<Float>?
    /// Live hit under the center reticle (smoothed). Held through short misses so the tape
    /// doesn't vanish while turning; `liveHitIsFresh` says whether it's current.
    private(set) var liveHit: SurfaceHit?
    private(set) var liveHitIsFresh = false
    private(set) var missedHit = false
    private(set) var surfaceReady = false

    let usesMockData = !DeviceInfo.supportsLiDAR
    let arController = ARScanController()

    private var mockSeed: Float = 0
    /// Surface of point A — later same-face hits within ~2 cm micro-snap onto it.
    @ObservationIgnored private var firstPlane: RulerGeometry.Plane?
    @ObservationIgnored private var lastFreshHitAt: Date?
    /// How long the last hit keeps the reticle "locked" after depth drops out.
    private static let hitGraceSeconds: TimeInterval = 0.5
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let world = RulerWorldRenderer()

    var distanceMeters: Float? {
        guard let pointA, let pointB else { return nil }
        return simd_distance(pointA, pointB)
    }

    /// Final distance once both points are placed.
    var distanceMm: Int? {
        guard let pointA, let pointB else { return nil }
        return RulerGeometry.distanceMm(from: pointA, to: pointB)
    }

    /// Live tape length while placing the second point.
    var liveDistanceMm: Int? {
        if let distanceMm { return distanceMm }
        guard let pointA, let live = liveHit?.position else { return nil }
        return RulerGeometry.distanceMm(from: pointA, to: live)
    }

    var needsCameraAccess: Bool {
        !usesMockData && AVCaptureDevice.authorizationStatus(for: .video) == .denied
    }

    /// A fresh depth hit is enough. White walls often lack visual features; only motion
    /// or missing tracking blocks placement.
    var canPlacePoint: Bool {
        if usesMockData { return phase == .measuring }
        return phase == .measuring
            && arController.isRunning
            && !arController.rulerPlacementBlocked
            && liveHit != nil
            && liveHitIsFresh
    }

    var isComplete: Bool { pointA != nil && pointB != nil }

    var coachingKey: String {
        switch phase {
        case .idle:
            return usesMockData ? "ruler.mock.coaching" : "ruler.coaching"
        case .calibrating:
            return "ruler.calibrating"
        case .measuring:
            if !usesMockData, !surfaceReady || !liveHitIsFresh { return "ruler.find_surface" }
            if pointA == nil { return "ruler.mark_a" }
            if pointB == nil { return "ruler.mark_b" }
            return "ruler.measured"
        case .failed:
            return "ruler.failed"
        }
    }

    func start() {
        cancel()
        phase = .calibrating
        beginSession()
    }

    private func beginSession() {
        work?.cancel()
        resetMeasurementState()

        if usesMockData {
            phase = .measuring
            surfaceReady = true
            return
        }

        phase = .calibrating
        work = Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            guard allowed else {
                fail(String(localized: "scan.error.permission"))
                return
            }
            for _ in 0..<30 {
                guard !Task.isCancelled else { return }
                if arController.hasAttachedView { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            arController.start { [weak self] message in self?.fail(message) }
            attachWorldOverlay()
            await monitor()
        }
    }

    private func attachWorldOverlay() {
#if canImport(ARKit) && canImport(RealityKit)
        if let view = arController.attachedARView {
            world.attach(to: view)
        }
#endif
    }

    private func monitor() async {
        while !Task.isCancelled && (arController.isRunning || phase == .calibrating) {
            arController.refreshMeshStats()
            if arController.isRunning {
                if phase == .calibrating {
                    phase = .measuring
                }
                attachWorldOverlay()
                refreshLiveCursor()
                syncWorldOverlay()
            }
            try? await Task.sleep(for: .milliseconds(33))
        }
    }

    private func refreshLiveCursor() {
        if usesMockData {
            liveHit = SurfaceHit(position: SIMD3(0, 1, -2), normal: SIMD3(0, 0, 1), hasPlane: true)
            liveHitIsFresh = true
            surfaceReady = true
            return
        }

        guard let raw = arController.raycastSurfaceHit(at: nil) else {
            // Keep the last hit (and the tape) on screen; just stop allowing placement.
            let withinGrace = lastFreshHitAt.map { Date().timeIntervalSince($0) < Self.hitGraceSeconds } ?? false
            liveHitIsFresh = withinGrace && liveHit != nil
            if pointA == nil, !withinGrace { liveHit = nil }
            return
        }

        liveHit = RulerGeometry.smooth(previous: liveHit, next: snappedToFirstSurface(raw))
        liveHitIsFresh = true
        lastFreshHitAt = Date()
        surfaceReady = true
    }

    /// Same-face micro-snap onto point A's surface while placing B.
    private func snappedToFirstSurface(_ hit: SurfaceHit) -> SurfaceHit {
        guard let plane = firstPlane, pointA != nil, pointB == nil,
              RulerGeometry.isSameSurface(hitNormal: hit.normal, plane: plane)
        else { return hit }
        let snapped = RulerGeometry.snapToPlane(hit.position, plane: plane)
        guard snapped != hit.position else { return hit }
        return SurfaceHit(position: snapped, normal: plane.normal, hasPlane: hit.hasPlane)
    }

    private func syncWorldOverlay() {
        world.update(
            pointA: pointA,
            pointB: pointB,
            live: liveHit,
            showLivePreview: pointA != nil && pointB == nil
        )
    }

    /// Places the candidate the preview just showed (no separate precision raycast).
    func placePoint(at viewPoint: CGPoint? = nil) {
        guard phase == .measuring else { return }
        if !usesMockData, arController.rulerPlacementBlocked {
            missedHit = true
            return
        }

        let hit: SurfaceHit?
        if usesMockData {
            mockSeed += 1
            let x = (viewPoint.map { Float($0.x) } ?? mockSeed * 180) / 500
            let y = (viewPoint.map { Float($0.y) } ?? 200) / 800
            hit = SurfaceHit(position: SIMD3(x, 1.2 - y, -2.0), normal: SIMD3(0, 0, 1), hasPlane: true)
        } else if let viewPoint {
            hit = arController.raycastSurfaceHit(at: viewPoint).map(snappedToFirstSurface)
        } else {
            hit = liveHitIsFresh ? liveHit : nil
        }

        guard let hit else {
            missedHit = true
            return
        }
        missedHit = false
        surfaceReady = true

        if pointA == nil || pointB != nil {
            pointA = hit.position
            pointB = nil
            firstPlane = RulerGeometry.Plane(position: hit.position, normal: hit.normal)
        } else {
            pointB = hit.position
        }

        liveHit = hit
        syncWorldOverlay()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func undo() {
        missedHit = false
        if pointB != nil {
            pointB = nil
        } else if pointA != nil {
            pointA = nil
            firstPlane = nil
            liveHit = nil
        }
        syncWorldOverlay()
    }

    func clear() {
        resetMeasurementState()
        syncWorldOverlay()
    }

    func cancel() {
        work?.cancel()
        work = nil
        world.clear()
        arController.stop()
        phase = .idle
        resetMeasurementState()
    }

    private func resetMeasurementState() {
        pointA = nil
        pointB = nil
        liveHit = nil
        liveHitIsFresh = false
        lastFreshHitAt = nil
        missedHit = false
        surfaceReady = usesMockData
        mockSeed = 0
        firstPlane = nil
    }

    private func fail(_ message: String) {
        work?.cancel()
        work = nil
        world.clear()
        arController.stop()
        phase = .failed(message)
        resetMeasurementState()
    }
}
