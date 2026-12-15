import AVFoundation
import Foundation
import Observation
import simd

enum RulerPhase: Equatable {
    case idle
    case calibrating
    case measuring
    case failed(String)
}

/// Measure-app style two-point ruler: aim center dot, tap +, live tape between points.
@Observable
@MainActor
final class RulerSession {
    private(set) var phase: RulerPhase = .idle
    private(set) var pointA: SIMD3<Float>?
    private(set) var pointB: SIMD3<Float>?
    /// Live hit under the center reticle (updates continuously while measuring).
    private(set) var liveHit: SurfaceHit?
    private(set) var missedHit = false
    private(set) var surfaceReady = false

    let usesMockData = !DeviceInfo.supportsLiDAR
    let arController = ARScanController()

    private var mockSeed: Float = 0
    @ObservationIgnored private var work: Task<Void, Never>?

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

    var canPlacePoint: Bool {
        if usesMockData { return phase == .measuring }
        return phase == .measuring && arController.isRunning && liveHit != nil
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
        pointA = nil
        pointB = nil
        liveHit = nil
        missedHit = false
        surfaceReady = usesMockData
        mockSeed = 0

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
            // Wait briefly for ARContainerView.attach — same race Measure avoids by
            // not enabling + until tracking has a camera frame.
            for _ in 0..<30 {
                guard !Task.isCancelled else { return }
                if arController.hasAttachedView { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            arController.start { [weak self] message in self?.fail(message) }
            await monitor()
        }
    }

    private func monitor() async {
        while !Task.isCancelled && (arController.isRunning || phase == .calibrating) {
            arController.refreshMeshStats()
            if arController.isRunning {
                if phase == .calibrating {
                    phase = .measuring
                }
                refreshLiveCursor()
            }
            try? await Task.sleep(for: .milliseconds(33)) // ~30 Hz like Measure’s live tape
        }
    }

    private func refreshLiveCursor() {
        if usesMockData {
            liveHit = SurfaceHit(position: SIMD3(0, 1, -2), normal: SIMD3(0, 0, 1), hasPlane: true)
            surfaceReady = true
            return
        }
        guard let hit = arController.raycastSurfaceHit(at: nil) else {
            liveHit = nil
            // Keep last surfaceReady true once we've seen a plane so UI doesn't flicker.
            return
        }
        liveHit = hit
        if hit.hasPlane || arController.triangleCount > 400 {
            surfaceReady = true
        }
    }

    /// Places a point at the current center reticle (Measure + button) or a tap location.
    func placePoint(at viewPoint: CGPoint? = nil) {
        guard phase == .measuring else { return }

        let hit: SurfaceHit?
        if usesMockData {
            mockSeed += 1
            let x = (viewPoint.map { Float($0.x) } ?? mockSeed * 180) / 500
            let y = (viewPoint.map { Float($0.y) } ?? 200) / 800
            hit = SurfaceHit(position: SIMD3(x, 1.2 - y, -2.0), normal: SIMD3(0, 0, 1), hasPlane: true)
        } else if let viewPoint {
            hit = arController.raycastSurfaceHit(at: viewPoint)
        } else {
            hit = liveHit ?? arController.raycastSurfaceHit(at: nil)
        }

        guard let hit else {
            missedHit = true
            return
        }
        missedHit = false
        surfaceReady = true

        if pointA == nil {
            pointA = hit.position
            pointB = nil
        } else if pointB == nil {
            pointB = hit.position
        } else {
            // Measure: after a completed line, + starts a new measurement from a fresh first point.
            pointA = hit.position
            pointB = nil
        }
    }

    func undo() {
        missedHit = false
        if pointB != nil {
            pointB = nil
        } else if pointA != nil {
            pointA = nil
        }
    }

    func clear() {
        pointA = nil
        pointB = nil
        missedHit = false
        mockSeed = 0
    }

    func cancel() {
        work?.cancel()
        work = nil
        arController.stop()
        phase = .idle
        pointA = nil
        pointB = nil
        liveHit = nil
        missedHit = false
        surfaceReady = false
        mockSeed = 0
    }

    private func fail(_ message: String) {
        work?.cancel()
        work = nil
        arController.stop()
        phase = .failed(message)
        pointA = nil
        pointB = nil
        liveHit = nil
    }
}
