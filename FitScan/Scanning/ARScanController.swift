import Foundation
import Observation
import SwiftUI
import simd

#if canImport(ARKit)
import ARKit
import RealityKit
#endif

/// Owns the AR session, mesh accumulation, and screen→world raycasts.
/// The simulator uses the demo path without attaching an AR view.
@Observable
@MainActor
final class ARScanController {
    private(set) var isRunning = false
    private(set) var triangleCount = 0
    private(set) var isTrackingNormal = false
    private(set) var trackingHint: String?

    /// Estimator input only. This proxy does not measure the fraction of the wall scanned.
    var coverageScore: Double { min(1, Double(triangleCount) / 8_000) }

#if canImport(ARKit)
    @ObservationIgnored private weak var arView: ARView?
    @ObservationIgnored private var sessionDelegateBox: ARSessionDelegateBox?

    func attach(arView: ARView) {
        self.arView = arView
    }

    func start(onFailure: @escaping (String) -> Void) {
        guard DeviceInfo.supportsLiDAR else {
            onFailure(String(localized: "scan.no_lidar.message"))
            return
        }
        guard let arView else {
            onFailure(String(localized: "scan.error.camera"))
            return
        }

        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.vertical, .horizontal]
        config.environmentTexturing = .automatic
        config.sceneReconstruction = .mesh
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }

        let box = ARSessionDelegateBox(onFailure: onFailure)
        sessionDelegateBox = box
        arView.session.delegate = box
        arView.environment.sceneUnderstanding.options.insert(.occlusion)
        // Wireframe of LiDAR mesh triangles in world space (same idea as RoomPlan / Measure overlays).
        arView.debugOptions.insert(.showSceneUnderstanding)
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        isRunning = true
    }

    func stop() {
        arView?.debugOptions.remove(.showSceneUnderstanding)
        arView?.session.delegate = nil
        sessionDelegateBox = nil
        arView?.session.pause()
        isRunning = false
        triangleCount = 0
        isTrackingNormal = false
        trackingHint = nil
    }

    var cameraWorldPosition: SIMD3<Float>? {
        arView?.session.currentFrame?.camera.transform.translation
    }

    /// Project a world point into the AR view for corner-frame overlays.
    func projectToView(_ world: SIMD3<Float>) -> CGPoint? {
        arView?.project(world)
    }

    /// Use the center reticle for the accessible mark button, or the actual tap location.
    func raycastWorldPosition(at viewPoint: CGPoint?) -> SIMD3<Float>? {
        guard let arView, isRunning else { return nil }
        let point = viewPoint ?? CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)

        let geometryHits = arView.raycast(
            from: point,
            allowing: .existingPlaneGeometry,
            alignment: .vertical
        )
        let estimated = arView.raycast(
            from: point,
            allowing: .estimatedPlane,
            alignment: .vertical
        )
        guard let raw = geometryHits.first?.worldTransform.translation
            ?? estimated.first?.worldTransform.translation
        else { return nil }

        // Mirrors often push raycasts into a reflected room; snap to the nearest dense mesh face.
        return snapHitToNearbyMeshFace(raw) ?? raw
    }

    /// If LiDAR mesh shows a nearer wall face along the same ray, prefer that over a deep hit.
    private func snapHitToNearbyMeshFace(_ hit: SIMD3<Float>) -> SIMD3<Float>? {
        guard let camera = cameraWorldPosition else { return nil }
        let toHit = hit - camera
        let hitDepth = simd_length(toHit)
        guard hitDepth > 0.2 else { return nil }
        let direction = toHit / hitDepth

        let vertices = collectMeshVertices().vertices
        guard vertices.count >= 60 else { return nil }

        var depths: [Float] = []
        depths.reserveCapacity(128)
        for vertex in vertices {
            let offset = vertex - camera
            let along = simd_dot(offset, direction)
            guard along > 0.25, along < hitDepth * 1.45 else { continue }
            let lateral = simd_length(offset - direction * along)
            if lateral <= 0.10 {
                depths.append(along)
            }
        }
        guard depths.count >= 8 else { return nil }
        // Keep the nearer half of samples so a reflected room behind glass cannot win the vote.
        let sorted = depths.sorted()
        let nearCutoff = sorted[sorted.count / 2] + 0.04
        let nearDepths = depths.filter { $0 <= nearCutoff }
        guard let chosen = MeshGeometry.densestDepthBand(
            nearDepths.isEmpty ? depths : nearDepths,
            binMeters: 0.025,
            preferNearZero: false
        ) else { return nil }

        // Only snap when the raw hit is clearly farther than the mesh face (classic mirror miss).
        guard hitDepth - chosen > 0.045 else { return nil }
        return camera + direction * chosen
    }

    @discardableResult
    func collectMeshVertices() -> (vertices: [SIMD3<Float>], triangleCount: Int) {
        guard let arView,
              let anchors = arView.session.currentFrame?.anchors
        else {
            return ([], 0)
        }

        var vertices: [SIMD3<Float>] = []
        var triangles = 0

        for case let mesh as ARMeshAnchor in anchors {
            let extracted = Self.extractVertices(from: mesh)
            vertices.append(contentsOf: extracted.vertices)
            triangles += extracted.triangles
        }

        triangleCount = triangles
        return (vertices, triangles)
    }

    /// Sample telemetry at UI cadence. Transform mesh vertices only once, at finish.
    func refreshMeshStats() {
        guard let frame = arView?.session.currentFrame else {
            isTrackingNormal = false
            trackingHint = String(localized: "scan.tracking.initializing")
            triangleCount = 0
            return
        }
        switch frame.camera.trackingState {
        case .normal:
            trackingHint = nil
        case .limited(.excessiveMotion):
            trackingHint = String(localized: "scan.tracking.motion")
        case .limited(.insufficientFeatures):
            trackingHint = String(localized: "scan.tracking.features")
        default:
            trackingHint = String(localized: "scan.tracking.initializing")
        }
        isTrackingNormal = trackingHint == nil

        var tris = 0
        for case let anchor as ARMeshAnchor in frame.anchors {
            tris += anchor.geometry.faces.count
        }
        triangleCount = tris
    }

    private static func extractVertices(from anchor: ARMeshAnchor) -> (vertices: [SIMD3<Float>], triangles: Int) {
        let geometry = anchor.geometry
        let source = geometry.vertices
        let vertexCount = source.count
        var result: [SIMD3<Float>] = []
        result.reserveCapacity(vertexCount)

        let transform = anchor.transform
        for index in 0..<vertexCount {
            let vertex = Self.vertex(at: index, from: source)
            let local = SIMD4<Float>(vertex.x, vertex.y, vertex.z, 1)
            let world = transform * local
            result.append(SIMD3(world.x, world.y, world.z))
        }
        return (result, geometry.faces.count)
    }

    private static func vertex(at index: Int, from source: ARGeometrySource) -> SIMD3<Float> {
        assert(source.componentsPerVector == 3)
        let offset = source.offset + source.stride * index
        let pointer = source.buffer.contents().advanced(by: offset).assumingMemoryBound(to: Float.self)
        return SIMD3(pointer[0], pointer[1], pointer[2])
    }
#else
    var cameraWorldPosition: SIMD3<Float>? { nil }

    func start(onFailure: @escaping (String) -> Void) {
        onFailure(String(localized: "scan.no_lidar.message"))
    }

    func stop() {}
    func raycastWorldPosition(at viewPoint: CGPoint?) -> SIMD3<Float>? { nil }
    func projectToView(_ world: SIMD3<Float>) -> CGPoint? { nil }
    @discardableResult
    func collectMeshVertices() -> (vertices: [SIMD3<Float>], triangleCount: Int) { ([], 0) }
    func refreshMeshStats() {}
#endif
}

#if canImport(ARKit)
private final class ARSessionDelegateBox: NSObject, ARSessionDelegate {
    private let onFailure: (String) -> Void

    init(onFailure: @escaping (String) -> Void) {
        self.onFailure = onFailure
    }

    func sessionWasInterrupted(_ session: ARSession) {
        report(String(localized: "scan.error.interrupted"))
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        report(String(localized: "scan.error.camera"))
    }

    private func report(_ message: String) {
        // A stopped or retried scan releases its delegate; ignore queued failures from it.
        Task { @MainActor [weak self] in self?.onFailure(message) }
    }
}

private extension simd_float4x4 {
    var translation: SIMD3<Float> {
        SIMD3(columns.3.x, columns.3.y, columns.3.z)
    }
}
#endif
