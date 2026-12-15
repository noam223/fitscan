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

/// Measure-app style two-point ruler: aim center dot, tap +, live tape between points.
/// Accuracy pipeline combines MeasureWithAR (smooth + plane snap + tracking gate + 3D tape)
/// and TBXark/Ruler (place the same candidate the preview showed).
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
    /// Plane locked by the first point — second point snaps onto it near edges/corners.
    @ObservationIgnored private var firstPlane: RulerGeometry.Plane?
    /// Recent *raw* raycast positions (TBXark FocusSquare-style) for median lock on +.
    @ObservationIgnored private var rawSamples: [SurfaceHit] = []
    private static let rawSampleLimit = 10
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

    /// Live tape length while placing the second point (Measure-style).
    var liveDistanceMm: Int? {
        if let distanceMm { return distanceMm }
        guard let pointA, let live = liveHit?.position else { return nil }
        let meters = simd_distance(pointA, live)
        return Int((meters * MeshGeometry.metersToMm).rounded())
    }

    var needsCameraAccess: Bool {
        !usesMockData && AVCaptureDevice.authorizationStatus(for: .video) == .denied
    }

    /// Placement is only trustworthy while tracking is normal and a surface is locked.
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
            // Prefer a locked ARKit plane before placing — closes ~cm gaps vs Measure.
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

        guard let raw = arController.raycastSurfaceHit(at: nil) else {
            liveHit = nil
            rawSamples.removeAll(keepingCapacity: true)
            return
        }

        rawSamples.append(raw)
        if rawSamples.count > Self.rawSampleLimit {
            rawSamples.removeFirst(rawSamples.count - Self.rawSampleLimit)
        }

        var candidate = raw
        if pointA != nil, pointB == nil, let plane = firstPlane {
            let snapped = RulerGeometry.snapToPlane(raw.position, plane: plane)
            candidate = SurfaceHit(position: snapped, normal: plane.normal, hasPlane: raw.hasPlane)
        }

        // Preview stays smoothed; placement uses `precisionPlacementHit` (not this).
        liveHit = RulerGeometry.smooth(previous: liveHit, next: candidate)
        surfaceReady = true
    }

    /// Locked placement for +: plane-first raycast, else stable median of recent raw hits.
    /// Never places the smoothed preview pose — that lag was a common ~cm bias vs Measure.
    private func precisionPlacementHit(at viewPoint: CGPoint?) -> SurfaceHit? {
        if let precise = arController.raycastPrecisionHit(at: viewPoint) {
            if pointA != nil, pointB == nil, let plane = firstPlane {
                let snapped = RulerGeometry.snapToPlane(precise.position, plane: plane)
                return SurfaceHit(position: snapped, normal: plane.normal, hasPlane: precise.hasPlane)
            }
            return precise
        }

        let positions = rawSamples.map(\.position)
        if RulerGeometry.samplesAreStable(positions),
           let median = RulerGeometry.medianPosition(positions) {
            let normal = RulerGeometry.averageNormal(rawSamples.map(\.normal))
            let hasPlane = rawSamples.contains(where: \.hasPlane)
            var hit = SurfaceHit(position: median, normal: normal, hasPlane: hasPlane)
            if pointA != nil, pointB == nil, let plane = firstPlane {
                hit = SurfaceHit(
                    position: RulerGeometry.snapToPlane(median, plane: plane),
                    normal: plane.normal,
                    hasPlane: hasPlane
                )
            }
            return hit
        }

        return liveHit
    }

    private func syncWorldOverlay() {
        world.update(
            pointA: pointA,
            pointB: pointB,
            live: liveHit,
            showLivePreview: pointA != nil && pointB == nil
        )
    }

    /// Places a point at the current center reticle (Measure + button).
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
        } else {
            hit = precisionPlacementHit(at: viewPoint)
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
            rawSamples.removeAll(keepingCapacity: true)
        } else {
            // Lock both ends onto the first plane so out-of-plane noise doesn't inflate length.
            if let plane = firstPlane {
                pointA = RulerGeometry.projectOntoPlane(pointA ?? hit.position, plane: plane)
                pointB = RulerGeometry.projectOntoPlane(hit.position, plane: plane)
            } else {
                pointB = hit.position
            }
            rawSamples.removeAll(keepingCapacity: true)
        }

        // Snap the live preview to the locked point so the 3D tape doesn't jump after +.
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
        rawSamples.removeAll(keepingCapacity: true)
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
