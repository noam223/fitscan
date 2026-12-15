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

/// Two-point ruler following hunainiqbal/MeasureWithAR only (no TBXark mix):
/// raycast geometry → infinite → estimated, smooth cursor, place the previewed candidate,
/// snap micro-drift onto the first-point plane within 12 cm.
@Observable
@MainActor
final class RulerSession {
    private(set) var phase: RulerPhase = .idle
    private(set) var pointA: SIMD3<Float>?
    private(set) var pointB: SIMD3<Float>?
    /// Live hit under the center reticle (smoothed; updates continuously while measuring).
    private(set) var liveHit: SurfaceHit?
    private(set) var missedHit = false
    private(set) var surfaceReady = false

    let usesMockData = !DeviceInfo.supportsLiDAR
    let arController = ARScanController()

    private var mockSeed: Float = 0
    /// Surface of point A — MeasureWithAR snaps later hits within 12 cm onto it.
    @ObservationIgnored private var firstPlane: RulerGeometry.Plane?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let world = RulerWorldRenderer()

    var distanceMeters: Float? {
        guard let pointA, let pointB else { return nil }
        return simd_distance(pointA, pointB)
    }

    /// Final distance once both points are placed.
    var distanceMm: Int? {
        guard let meters = distanceMeters else { return nil }
        return Int((meters * MeshGeometry.metersToMm).rounded())
    }

    /// Live tape length while placing the second point.
    var liveDistanceMm: Int? {
        if let distanceMm { return distanceMm }
        guard let pointA, let live = liveHit?.position else { return nil }
        let meters = simd_distance(pointA, live)
        return Int((meters * MeshGeometry.metersToMm).rounded())
    }

    var needsCameraAccess: Bool {
        !usesMockData && AVCaptureDevice.authorizationStatus(for: .video) == .denied
    }

    /// MeasureWithAR gates placement on tracking + a live candidate under the reticle.
    var canPlacePoint: Bool {
        if usesMockData { return phase == .measuring }
        return phase == .measuring
            && arController.isRunning
            && arController.isTrackingNormal
            && liveHit != nil
    }

    var isComplete: Bool { pointA != nil && pointB != nil }

    var coachingKey: String {
        switch phase {
        case .idle:
            return usesMockData ? "ruler.mock.coaching" : "ruler.coaching"
        case .calibrating:
            return "ruler.calibrating"
        case .measuring:
            if !usesMockData, !surfaceReady { return "ruler.find_surface" }
            if !usesMockData, liveHit?.hasPlane != true { return "ruler.lock_plane" }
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
            surfaceReady = true
            return
        }

        // MeasureWithAR: miss clears the smoothed pose so the next hit starts fresh.
        guard let raw = arController.raycastSurfaceHit(at: nil) else {
            liveHit = nil
            return
        }

        var candidate = raw
        if let plane = firstPlane, pointA != nil, pointB == nil {
            let snapped = RulerGeometry.snapToPlane(raw.position, plane: plane)
            if snapped != raw.position {
                candidate = SurfaceHit(position: snapped, normal: plane.normal, hasPlane: raw.hasPlane)
            }
        }

        liveHit = RulerGeometry.smooth(previous: liveHit, next: candidate)
        surfaceReady = true
    }

    private func syncWorldOverlay() {
        world.update(
            pointA: pointA,
            pointB: pointB,
            live: liveHit,
            showLivePreview: pointA != nil && pointB == nil
        )
    }

    /// Places the candidate the preview just showed (MeasureWithAR `placePoint`).
    func placePoint(at viewPoint: CGPoint? = nil) {
        guard phase == .measuring else { return }
        if !usesMockData, !arController.isTrackingNormal {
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
            // Explicit tap location: re-raycast there, then same snap as the live cursor.
            guard var raw = arController.raycastSurfaceHit(at: viewPoint) else {
                missedHit = true
                return
            }
            if let plane = firstPlane, pointA != nil, pointB == nil {
                let snapped = RulerGeometry.snapToPlane(raw.position, plane: plane)
                if snapped != raw.position {
                    raw = SurfaceHit(position: snapped, normal: plane.normal, hasPlane: raw.hasPlane)
                }
            }
            hit = raw
        } else {
            // + button: consume the live candidate so placement matches the preview.
            hit = liveHit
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
