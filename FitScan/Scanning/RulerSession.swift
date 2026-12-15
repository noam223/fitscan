import AVFoundation
import Foundation
import Observation
import simd

enum RulerPhase: Equatable {
    case idle
    case ready
    case markFirst
    case markSecond
    case measured
    case failed(String)
}

/// Two-point LiDAR ruler for calibration checks (wall-to-wall, opening width, etc.).
@Observable
@MainActor
final class RulerSession {
    private(set) var phase: RulerPhase = .idle
    private(set) var pointA: SIMD3<Float>?
    private(set) var pointB: SIMD3<Float>?
    private(set) var missedHit = false

    let usesMockData = !DeviceInfo.supportsLiDAR
    let arController = ARScanController()

    /// Mock world hits keyed by tap X so simulator can still exercise the UI.
    private var mockSeed: Float = 0

    var distanceMeters: Float? {
        guard let pointA, let pointB else { return nil }
        return simd_distance(pointA, pointB)
    }

    var distanceMm: Int? {
        guard let meters = distanceMeters else { return nil }
        return Int((meters * MeshGeometry.metersToMm).rounded())
    }

    var needsCameraAccess: Bool {
        !usesMockData && AVCaptureDevice.authorizationStatus(for: .video) == .denied
    }

    var instructionKey: String {
        switch phase {
        case .idle, .ready:
            return usesMockData ? "ruler.mock.coaching" : "ruler.coaching"
        case .markFirst:
            return "ruler.mark_a"
        case .markSecond:
            return "ruler.mark_b"
        case .measured:
            return "ruler.measured"
        case .failed:
            return "ruler.failed"
        }
    }

    func start() {
        cancel()
        phase = .ready
    }

    func beginMeasuring() {
        guard phase == .ready || phase == .measured else { return }
        pointA = nil
        pointB = nil
        missedHit = false
        mockSeed = 0

        if usesMockData {
            phase = .markFirst
            return
        }

        phase = .markFirst
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard allowed else {
                fail(String(localized: "scan.error.permission"))
                return
            }
            arController.start { [weak self] message in self?.fail(message) }
        }
    }

    func mark(at viewPoint: CGPoint? = nil) {
        switch phase {
        case .markFirst, .markSecond:
            break
        default:
            return
        }

        guard let hit = worldHit(at: viewPoint) else {
            missedHit = true
            return
        }
        missedHit = false

        if phase == .markFirst {
            pointA = hit
            pointB = nil
            phase = .markSecond
        } else {
            pointB = hit
            phase = .measured
            if !usesMockData {
                arController.refreshMeshStats()
            }
        }
    }

    func undo() {
        missedHit = false
        switch phase {
        case .markSecond:
            pointA = nil
            phase = .markFirst
        case .measured:
            pointB = nil
            phase = .markSecond
            if !usesMockData, !arController.isRunning {
                arController.start { [weak self] message in self?.fail(message) }
            }
        default:
            break
        }
    }

    func clear() {
        pointA = nil
        pointB = nil
        missedHit = false
        mockSeed = 0
        if phase == .measured || phase == .markFirst || phase == .markSecond {
            phase = usesMockData || arController.isRunning ? .markFirst : .ready
        }
    }

    func cancel() {
        arController.stop()
        phase = .idle
        pointA = nil
        pointB = nil
        missedHit = false
        mockSeed = 0
    }

    private func fail(_ message: String) {
        arController.stop()
        phase = .failed(message)
        pointA = nil
        pointB = nil
    }

    private func worldHit(at viewPoint: CGPoint?) -> SIMD3<Float>? {
        if usesMockData {
            mockSeed += 1
            let x = (viewPoint.map { Float($0.x) } ?? mockSeed * 180) / 500
            let y = (viewPoint.map { Float($0.y) } ?? 200) / 800
            return SIMD3(x, 1.2 - y, -2.0)
        }
        return arController.raycastSurface(at: viewPoint)
    }
}
