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

/// Four wall corners, clockwise from bottom-left. Used for manual marking when the wall's
/// edges can't be found in the mesh.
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

    var inOrder: [SIMD3<Float>] { [bottomLeft, bottomRight, topRight, topLeft] }
}

/// Coordinates a wall scan. On Simulator / devices without LiDAR, produces mock results.
@Observable
@MainActor
final class ScanSession {
    private(set) var phase: ScanPhase = .idle
    private(set) var edgeStep: EdgeMarkStep = .bottomLeft
    private(set) var missedEdge = false
    /// The mesh didn't show the wall's edges, so the user is marking corners by hand.
    private(set) var autoDetectFailed = false
    /// Corners marked so far (for mock overlay + undo).
    private(set) var markedCornerCount = 0
    /// Wall outline found in the current mesh under the reticle, refreshed while capturing.
    private(set) var liveWallCorners: WallCornerHits?
    /// Edges that met a real floor/ceiling/side wall in the live outline (nil until found).
    private(set) var liveBoundedEdges: Int?
    /// Nearby mesh under the reticle looks like mirror / glass depth phantoms.
    private(set) var liveMirrorRisk = false
    var mockScenario: MockScanScenario = .nicheWithSkirting

    let usesMockData = !DeviceInfo.supportsLiDAR
    let arController = ARScanController()

    private let estimator = DimensionEstimator()
    private var markedHits: [EdgeMarkStep: SIMD3<Float>] = [:]
    private var cornerRays: [EdgeMarkStep: CornerRay] = [:]
    private var wallAnchor: SIMD3<Float>?
    private var startedAt: Date?
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Minimum mesh before measuring is unlocked.
    let meshTarget = LiveScanQuality.minimumTriangles

    /// Live quality % + causes while capturing / marking (before final ±).
    var liveQuality: LiveScanQuality {
        LiveScanQuality.live(
            LiveScanQuality.Input(
                triangles: arController.triangleCount,
                trackingNormal: arController.isTrackingNormal || usesMockData,
                hasWallOutline: liveWallCorners != nil || usesMockData,
                mirrorRisk: liveMirrorRisk,
                boundedEdges: liveBoundedEdges
            )
        )
    }

    var canMarkEdges: Bool {
        arController.isTrackingNormal && arController.triangleCount >= meshTarget
    }

    /// Manually marked corners in mark order (BL → BR → TR → TL).
    var markedWorldCorners: [SIMD3<Float>] {
        EdgeMarkStep.allCases.prefix(markedCornerCount).compactMap { markedHits[$0] }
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
            await monitor()
        }
    }

    /// Tracking / mesh telemetry, plus a live wall outline about once a second while capturing.
    private func monitor() async {
        var lastReady = Date()
        var tick = 0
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

            tick += 1
            // Refresh outline + live quality causes ~1/s once some mesh exists (not only after unlock).
            if phase == .capturing, tick % 4 == 0, arController.triangleCount >= 200 {
                await refreshLiveOutline()
            }
        }
    }

    private func refreshLiveOutline() async {
        guard let anchor = arController.raycastWorldPosition(at: nil) else {
            liveWallCorners = nil
            liveBoundedEdges = nil
            return
        }
        let vertices = arController.collectMeshVertices().vertices
        let camera = arController.cameraWorldPosition
        let detection = await Task.detached(priority: .utility) {
            WallBoundsDetector.detect(vertices: vertices, anchor: anchor, camera: camera)
        }.value
        guard !Task.isCancelled, phase == .capturing else { return }
        liveWallCorners = detection?.corners
        liveBoundedEdges = detection?.boundedEdges
        // Keep the last known risk briefly when outline flickers; clear only on a clean fit.
        if let detection {
            liveMirrorRisk = detection.rejectedRatio > 0.25
        } else if arController.triangleCount >= meshTarget {
            // No outline yet — still probe nearby mesh for mirror phantoms.
            liveMirrorRisk = Self.nearbyMirrorRisk(vertices: vertices, anchor: anchor, camera: camera)
        }
    }

    /// Cheap mirror/glass signal from depth outliers around the reticle (same idea as final tips).
    private static func nearbyMirrorRisk(
        vertices: [SIMD3<Float>],
        anchor: SIMD3<Float>,
        camera: SIMD3<Float>?
    ) -> Bool {
        let nearby = vertices.filter { simd_distance_squared($0, anchor) < 0.36 }
        guard nearby.count >= 40,
              let fitted = MeshGeometry.fitPlaneRejectingDepthOutliers(points: nearby, camera: camera)
        else { return false }
        return fitted.rejectedRatio > 0.25
    }

    /// One tap: take the wall under the reticle and find its edges in the mesh.
    func measureWall() {
        guard phase == .capturing else { return }
        if usesMockData {
            sampleProfile()
            return
        }
        guard canMarkEdges, let anchor = arController.raycastWorldPosition(at: nil) else {
            missedEdge = true
            return
        }
        missedEdge = false
        wallAnchor = anchor
        sampleProfile()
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
        markedHits[edgeStep] = hit
        cornerRays[edgeStep] = usesMockData ? nil : arController.cameraRay(at: point)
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
        markedHits[previous] = nil
        cornerRays[previous] = nil
        edgeStep = previous
        markedCornerCount = previous.rawValue
        missedEdge = false
    }

    func resetEdges() {
        markedHits = [:]
        cornerRays = [:]
        edgeStep = .bottomLeft
        markedCornerCount = 0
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

        arController.refreshMeshStats()
        let mesh = arController.collectMeshVertices()
        let camera = arController.cameraWorldPosition
        var input = WallEstimateInput(
            vertices: mesh.vertices,
            corners: WallCornerHits(bottomLeft: .zero, bottomRight: .zero, topRight: .zero, topLeft: .zero),
            triangleCount: mesh.triangleCount,
            coverageScore: arController.coverageScore,
            trackingNormal: arController.isTrackingNormal,
            durationSeconds: elapsedSeconds,
            cameraPosition: camera
        )

        if let corners = completedCorners {
            input.corners = corners
            input.cornerRays = completedCornerRays
        } else if let anchor = wallAnchor,
                  let detection = WallBoundsDetector.detect(vertices: mesh.vertices, anchor: anchor, camera: camera) {
            input.corners = detection.corners
            input.autoBoundedEdges = detection.boundedEdges
        } else {
            // Edges not visible in the mesh: keep the session running and mark by hand.
            wallAnchor = nil
            autoDetectFailed = true
            resetEdges()
            phase = .markEdges
            work = Task { await monitor() }
            return
        }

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
        wallAnchor = nil
        liveWallCorners = nil
        liveBoundedEdges = nil
        liveMirrorRisk = false
        autoDetectFailed = false
        resetEdges()
    }

    private func fail(_ message: String) {
        cancel()
        phase = .failed(message)
    }

    /// Rays in BL, BR, TR, TL order, or nil if any corner lacks one.
    private var completedCornerRays: [CornerRay]? {
        let rays = EdgeMarkStep.allCases.compactMap { cornerRays[$0] }
        return rays.count == EdgeMarkStep.allCases.count ? rays : nil
    }

    private var completedCorners: WallCornerHits? {
        guard let bl = markedHits[.bottomLeft],
              let br = markedHits[.bottomRight],
              let tr = markedHits[.topRight],
              let tl = markedHits[.topLeft]
        else { return nil }
        return WallCornerHits(bottomLeft: bl, bottomRight: br, topRight: tr, topLeft: tl)
    }
}
