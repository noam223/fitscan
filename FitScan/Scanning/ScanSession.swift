import Foundation
import Observation
import simd

enum ScanPhase: Equatable {
    case idle
    case coaching
    case capturing
    case markEdges
    case sampleProfile
    case finished(ScanResult)
    case failed(String)
}

enum EdgeMarkStep: Equatable {
    case needLeft
    case needRight
    case complete
}

/// Coordinates a wall scan. On Simulator / devices without LiDAR, produces mock results.
@Observable
@MainActor
final class ScanSession {
    private(set) var phase: ScanPhase = .idle
    private(set) var usesMockData: Bool = false
    private(set) var elapsedSeconds: Double = 0
    private(set) var edgeStep: EdgeMarkStep = .needLeft
    private(set) var leftHit: SIMD3<Float>?
    private(set) var rightHit: SIMD3<Float>?
    private(set) var statusMessage: String?
    var mockScenario: MockScanScenario = .nicheWithSkirting

    let arController = ARScanController()

    private let profiler: MeshProfiler
    private let estimator: DimensionEstimator
    private var startedAt: Date?

    init(
        profiler: MeshProfiler = MeshProfiler(),
        estimator: DimensionEstimator = DimensionEstimator()
    ) {
        self.profiler = profiler
        self.estimator = estimator
    }

    var supportsHardwareScan: Bool {
        DeviceInfo.supportsLiDAR
    }

    var coverageScore: Double {
        arController.coverageScore
    }

    var triangleCount: Int {
        arController.triangleCount
    }

    func start() {
        usesMockData = !supportsHardwareScan
        startedAt = Date()
        elapsedSeconds = 0
        edgeStep = .needLeft
        leftHit = nil
        rightHit = nil
        statusMessage = nil
        phase = .coaching
    }

    func beginCapture() {
        statusMessage = nil
        phase = .capturing

        if usesMockData {
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                guard case .capturing = phase else { return }
                phase = .markEdges
                edgeStep = .needLeft
            }
            return
        }

        arController.start()
        if let error = arController.lastError {
            phase = .failed(error)
            return
        }

        Task {
            // Give the user time to walk the wall while mesh builds.
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(400))
                guard case .capturing = phase else { return }
                arController.refreshMeshStats()
                if arController.triangleCount >= 1_200 && arController.coverageScore >= 0.15 {
                    break
                }
            }
            guard case .capturing = phase else { return }
            phase = .markEdges
            edgeStep = .needLeft
            statusMessage = String(localized: "scan.mark_left")
        }
    }

    /// Screen tap during edge marking (device path).
    func handleTap(at viewPoint: CGPoint) {
        guard case .markEdges = phase, !usesMockData else { return }
        guard let world = arController.raycastWorldPosition(at: viewPoint) else {
            statusMessage = String(localized: "scan.tap_miss")
            return
        }

        switch edgeStep {
        case .needLeft:
            leftHit = world
            edgeStep = .needRight
            statusMessage = String(localized: "scan.mark_right")
        case .needRight:
            rightHit = world
            edgeStep = .complete
            statusMessage = nil
            confirmEdges()
        case .complete:
            break
        }
    }

    func confirmEdges() {
        phase = .sampleProfile
        statusMessage = String(localized: "scan.sample_profile")

        Task {
            try? await Task.sleep(for: .milliseconds(usesMockData ? 700 : 200))
            guard case .sampleProfile = phase else { return }
            finish()
        }
    }

    /// Simulator shortcut: skip taps and finish with mock edges.
    func confirmMockEdges() {
        guard usesMockData else { return }
        leftHit = SIMD3(-0.9, 1.2, -1.5)
        rightHit = SIMD3(0.9, 1.2, -1.5)
        edgeStep = .complete
        confirmEdges()
    }

    func finish() {
        if let startedAt {
            elapsedSeconds = Date().timeIntervalSince(startedAt)
        }

        if usesMockData {
            let result = mockScenario.makeResult(duration: elapsedSeconds)
            phase = .finished(result)
            arController.stop()
            return
        }

        guard let left = leftHit, let right = rightHit else {
            phase = .failed(String(localized: String.LocalizationValue(MeasurementFailure.missingEdges.localizationKey)))
            return
        }

        let mesh = arController.collectMeshVertices()
        let input = WallEstimateInput(
            vertices: mesh.vertices,
            left: left,
            right: right,
            triangleCount: mesh.triangleCount,
            coverageScore: arController.coverageScore,
            trackingNormal: arController.isTrackingNormal,
            durationSeconds: elapsedSeconds,
            skirting: estimateSkirting(vertices: mesh.vertices, left: left, right: right)
        )

        switch estimator.estimateWall(input) {
        case .success(let result):
            phase = .finished(result)
        case .failure(let failure):
            phase = .failed(String(localized: String.LocalizationValue(failure.localizationKey)))
        }
        arController.pause()
    }

    func cancel() {
        arController.stop()
        phase = .idle
        startedAt = nil
        elapsedSeconds = 0
        leftHit = nil
        rightHit = nil
        edgeStep = .needLeft
        statusMessage = nil
    }

    func reset() {
        cancel()
    }

    func retryAfterFailure() {
        leftHit = nil
        rightHit = nil
        edgeStep = .needLeft
        statusMessage = nil
        phase = .coaching
        arController.stop()
    }

    /// Heuristic skirting: look for a forward bump near the floor in the wall strip.
    private func estimateSkirting(vertices: [SIMD3<Float>], left: SIMD3<Float>, right: SIMD3<Float>) -> SkirtingInfo {
        let mid = (left + right) / 2
        let nearFloor = vertices.filter { p in
            abs(p.x - mid.x) < 1.2
                && abs(p.z - mid.z) < 1.2
                && p.y > mid.y - 1.6
                && p.y < mid.y - 0.2
        }
        guard nearFloor.count > 30 else { return .none }

        // Compare depth of lowest band vs band just above (~12–20 cm).
        let sorted = nearFloor.sorted { $0.y < $1.y }
        let lowBand = Array(sorted.prefix(max(10, sorted.count / 5)))
        let higherStart = sorted.count / 4
        let highBand = Array(sorted[higherStart..<min(sorted.count, higherStart + lowBand.count)])
        guard !lowBand.isEmpty, !highBand.isEmpty else { return .none }

        let planeGuess = MeshGeometry.fitPlane(points: highBand)?.plane
        guard let plane = planeGuess else { return .none }

        let lowOffset = lowBand.map { abs(plane.signedDistance($0)) }.reduce(0, +) / Float(lowBand.count)
        let highOffset = highBand.map { abs(plane.signedDistance($0)) }.reduce(0, +) / Float(highBand.count)
        let thicknessM = max(0, lowOffset - highOffset)

        // Polymer skirting ~8–20 mm; ignore noise under 6 mm.
        guard thicknessM >= 0.006, thicknessM <= 0.04 else { return .none }

        let heightM = (lowBand.map(\.y).max() ?? 0) - (lowBand.map(\.y).min() ?? 0)
        let heightMm = Int((max(heightM, 0.04) * 1000).rounded())
        let thicknessMm = Int((thicknessM * 1000).rounded())
        return .leftInPlace(heightMm: min(120, max(40, heightMm)), thicknessMm: thicknessMm)
    }
}
