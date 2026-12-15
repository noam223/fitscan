import AVFoundation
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

/// Four wall corners, clockwise from bottom-left — improves width/height vs mid-height edges alone.
enum EdgeMarkStep: Int, CaseIterable, Equatable {
    case bottomLeft
    case bottomRight
    case topRight
    case topLeft

    var next: EdgeMarkStep? {
        EdgeMarkStep(rawValue: rawValue + 1)
    }

    var previous: EdgeMarkStep? {
        EdgeMarkStep(rawValue: rawValue - 1)
    }

    var localizationKey: String {
        switch self {
        case .bottomLeft: "scan.corner.bottom_left"
        case .bottomRight: "scan.corner.bottom_right"
        case .topRight: "scan.corner.top_right"
        case .topLeft: "scan.corner.top_left"
        }
    }

    var instructionKey: String {
        switch self {
        case .bottomLeft: "scan.mark_bottom_left"
        case .bottomRight: "scan.mark_bottom_right"
        case .topRight: "scan.mark_top_right"
        case .topLeft: "scan.mark_top_left"
        }
    }
}

struct WallCornerHits: Equatable {
    var bottomLeft: SIMD3<Float>
    var bottomRight: SIMD3<Float>
    var topRight: SIMD3<Float>
    var topLeft: SIMD3<Float>
}

/// Coordinates a wall scan. On Simulator / devices without LiDAR, produces mock results.
@Observable
@MainActor
final class ScanSession {
    private(set) var phase: ScanPhase = .idle
    private(set) var edgeStep: EdgeMarkStep = .bottomLeft
    private(set) var missedEdge = false
    /// Corners marked so far (for mock overlay + undo).
    private(set) var markedCornerCount = 0
    /// Screen-space marks for the on-screen frame (stable while the camera moves).
    private(set) var markedScreenPoints: [CGPoint] = []
    var mockScenario: MockScanScenario = .nicheWithSkirting

    let usesMockData = !DeviceInfo.supportsLiDAR
    let arController = ARScanController()

    private let estimator = DimensionEstimator()
    private var bottomLeftHit: SIMD3<Float>?
    private var bottomRightHit: SIMD3<Float>?
    private var topRightHit: SIMD3<Float>?
    private var topLeftHit: SIMD3<Float>?
    private var cornerRays: [EdgeMarkStep: CornerRay] = [:]
    private var startedAt: Date?
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Minimum mesh before corner marking is unlocked.
    let meshTarget = LiveScanQuality.minimumTriangles

    /// Live quality % + tip while capturing / marking (before final ±).
    var liveQuality: LiveScanQuality {
        LiveScanQuality.live(
            triangles: arController.triangleCount,
            trackingNormal: arController.isTrackingNormal || usesMockData
        )
    }

    var canMarkEdges: Bool {
        arController.isTrackingNormal && arController.triangleCount >= meshTarget
    }

    var needsCameraAccess: Bool {
        !usesMockData && AVCaptureDevice.authorizationStatus(for: .video) == .denied
    }

    func start() {
        cancel()
        phase = .coaching
    }

    func beginCapture() {
        guard phase == .coaching else { return }
        phase = .capturing
        work = Task {
            guard !Task.isCancelled else { return }
            if usesMockData {
                startedAt = Date()
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                phase = .markEdges
                return
            }

            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            guard allowed else {
                fail(String(localized: "scan.error.permission"))
                return
            }

            startedAt = Date()
            arController.start { [weak self] message in self?.fail(message) }
            var lastReady = Date()
            while !Task.isCancelled && arController.isRunning {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                arController.refreshMeshStats()
                let ready = phase == .markEdges ? arController.isTrackingNormal : canMarkEdges
                if ready {
                    lastReady = Date()
                } else if Date().timeIntervalSince(lastReady) > 30 {
                    fail(String(localized: "scan.error.insufficient_mesh"))
                    return
                }
            }
        }
    }

    func beginMarking() {
        guard phase == .capturing, canMarkEdges else { return }
        phase = .markEdges
    }

    func markEdge(at point: CGPoint? = nil) {
        guard phase == .markEdges else { return }
        var hit: SIMD3<Float>?
        if !usesMockData {
            guard arController.isTrackingNormal else { return }
            hit = arController.raycastWorldPosition(at: point)
            guard hit != nil else {
                missedEdge = true
                return
            }
        }
        missedEdge = false
        switch edgeStep {
        case .bottomLeft: bottomLeftHit = hit
        case .bottomRight: bottomRightHit = hit
        case .topRight: topRightHit = hit
        case .topLeft: topLeftHit = hit
        }
        cornerRays[edgeStep] = usesMockData ? nil : arController.cameraRay(at: point)
        let screen = point ?? arController.reticlePoint ?? markedScreenPoints.last ?? .zero
        if markedScreenPoints.count > edgeStep.rawValue {
            markedScreenPoints = Array(markedScreenPoints.prefix(edgeStep.rawValue))
        }
        markedScreenPoints.append(screen)
        markedCornerCount = edgeStep.rawValue + 1
        if let next = edgeStep.next {
            edgeStep = next
        } else {
            sampleProfile()
        }
    }

    func undoLastCorner() {
        guard phase == .markEdges, let previous = edgeStep.previous else {
            resetEdges()
            return
        }
        switch edgeStep {
        case .bottomLeft:
            break
        case .bottomRight:
            bottomLeftHit = nil
        case .topRight:
            bottomRightHit = nil
        case .topLeft:
            topRightHit = nil
        }
        cornerRays[previous] = nil
        if !markedScreenPoints.isEmpty {
            markedScreenPoints.removeLast()
        }
        edgeStep = previous
        markedCornerCount = previous.rawValue
        missedEdge = false
    }

    func resetEdges() {
        bottomLeftHit = nil
        bottomRightHit = nil
        topRightHit = nil
        topLeftHit = nil
        cornerRays = [:]
        edgeStep = .bottomLeft
        markedCornerCount = 0
        markedScreenPoints = []
        missedEdge = false
    }

    private func sampleProfile() {
        work?.cancel()
        phase = .sampleProfile
        work = Task {
            if usesMockData {
                try? await Task.sleep(for: .milliseconds(700))
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled else { return }
            finish()
        }
    }

    private func finish() {
        let elapsedSeconds = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        if usesMockData {
            let result = mockScenario.makeResult(duration: elapsedSeconds)
            phase = .finished(result)
            return
        }

        guard let corners = completedCorners else {
            fail(String(localized: "scan.error.missing_edges"))
            return
        }

        arController.refreshMeshStats()
        let mesh = arController.collectMeshVertices()
        let left = (corners.bottomLeft + corners.topLeft) / 2
        let right = (corners.bottomRight + corners.topRight) / 2
        let input = WallEstimateInput(
            vertices: mesh.vertices,
            corners: corners,
            triangleCount: mesh.triangleCount,
            coverageScore: arController.coverageScore,
            trackingNormal: arController.isTrackingNormal,
            durationSeconds: elapsedSeconds,
            skirting: estimateSkirting(vertices: mesh.vertices, left: left, right: right),
            cameraPosition: arController.cameraWorldPosition,
            cornerRays: completedCornerRays
        )

        arController.stop()
        switch estimator.estimateWall(input) {
        case .success(let result):
            phase = .finished(result)
        case .failure(let failure):
            phase = .failed(String(localized: String.LocalizationValue(failure.localizationKey)))
        }
    }

    func cancel() {
        work?.cancel()
        work = nil
        arController.stop()
        phase = .idle
        startedAt = nil
        resetEdges()
    }

    private func fail(_ message: String) {
        cancel()
        phase = .failed(message)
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

    /// Rays in BL, BR, TR, TL order, or nil if any corner lacks one.
    private var completedCornerRays: [CornerRay]? {
        let rays = EdgeMarkStep.allCases.compactMap { cornerRays[$0] }
        return rays.count == EdgeMarkStep.allCases.count ? rays : nil
    }

    private var completedCorners: WallCornerHits? {
        guard let bl = bottomLeftHit,
              let br = bottomRightHit,
              let tr = topRightHit,
              let tl = topLeftHit
        else { return nil }
        return WallCornerHits(bottomLeft: bl, bottomRight: br, topRight: tr, topLeft: tl)
    }
}
