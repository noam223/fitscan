import Foundation
import Observation
import SwiftUI
import simd

#if canImport(ARKit)
import ARKit
import RealityKit
#endif

enum ARTrackingQuality: Equatable {
    case unknown
    case limited(String)
    case normal
}

/// Owns the AR session, mesh accumulation, and screen→world raycasts.
/// Safe on Simulator: `isSupported` is false and methods no-op.
@Observable
@MainActor
final class ARScanController: NSObject {
    private(set) var isRunning = false
    private(set) var triangleCount = 0
    private(set) var trackingQuality: ARTrackingQuality = .unknown
    private(set) var meshVertexCount = 0
    private(set) var lastError: String?

    /// 0…1 rough coverage proxy from triangle growth while capturing.
    private(set) var coverageScore: Double = 0

#if canImport(ARKit)
    weak var arView: ARView?
    private var sessionDelegateBox: ARSessionDelegateBox?
    private var peakTriangles: Int = 0
#endif

    var isSupported: Bool {
        DeviceInfo.supportsLiDAR
    }

    var isTrackingNormal: Bool {
        trackingQuality == .normal
    }

#if canImport(ARKit)
    func attach(arView: ARView) {
        self.arView = arView
        let box = ARSessionDelegateBox(owner: self)
        sessionDelegateBox = box
        arView.session.delegate = box
    }

    func start() {
        lastError = nil
        guard isSupported else {
            lastError = String(localized: "scan.no_lidar.message")
            return
        }
        guard let arView else {
            lastError = "AR view missing"
            return
        }

        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.vertical, .horizontal]
        config.environmentTexturing = .automatic
        guard ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) else {
            lastError = String(localized: "scan.no_lidar.message")
            return
        }
        config.sceneReconstruction = .mesh
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }

        arView.debugOptions.insert(.showSceneUnderstanding)
        arView.environment.sceneUnderstanding.options.insert(.occlusion)
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        isRunning = true
        peakTriangles = 0
        coverageScore = 0
        refreshMeshStats()
    }

    func pause() {
        arView?.session.pause()
        isRunning = false
    }

    func stop() {
        arView?.session.pause()
        isRunning = false
        triangleCount = 0
        meshVertexCount = 0
        coverageScore = 0
        trackingQuality = .unknown
    }

    /// Raycast from a view point onto mesh / vertical geometry.
    func raycastWorldPosition(at viewPoint: CGPoint) -> SIMD3<Float>? {
        guard let arView else { return nil }

        let geometryHits = arView.raycast(
            from: viewPoint,
            allowing: .existingPlaneGeometry,
            alignment: .any
        )
        if let hit = geometryHits.first {
            return hit.worldTransform.translation
        }

        let estimated = arView.raycast(
            from: viewPoint,
            allowing: .estimatedPlane,
            alignment: .vertical
        )
        if let hit = estimated.first {
            return hit.worldTransform.translation
        }

        if let query = arView.makeRaycastQuery(
            from: viewPoint,
            allowing: .existingPlaneGeometry,
            alignment: .vertical
        ) {
            if let hit = arView.session.raycast(query).first {
                return hit.worldTransform.translation
            }
        }
        return nil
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

        meshVertexCount = vertices.count
        triangleCount = triangles
        peakTriangles = max(peakTriangles, triangles)
        coverageScore = min(1, Double(triangles) / 8_000)
        return (vertices, triangles)
    }

    func refreshMeshStats() {
        _ = collectMeshVertices()
    }

    fileprivate func handleFrame(_ frame: ARFrame) {
        switch frame.camera.trackingState {
        case .normal:
            trackingQuality = .normal
        case .notAvailable:
            trackingQuality = .limited("notAvailable")
        case .limited(let reason):
            trackingQuality = .limited(String(describing: reason))
        @unknown default:
            trackingQuality = .unknown
        }

        let meshAnchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        var tris = 0
        for anchor in meshAnchors {
            tris += anchor.geometry.faces.count
        }
        triangleCount = tris
        peakTriangles = max(peakTriangles, tris)
        coverageScore = min(1, Double(tris) / 8_000)
    }

    fileprivate func setSessionError(_ message: String) {
        lastError = message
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
    func start() {
        lastError = String(localized: "scan.no_lidar.message")
    }

    func pause() {}
    func stop() {}
    func raycastWorldPosition(at viewPoint: CGPoint) -> SIMD3<Float>? { nil }
    @discardableResult
    func collectMeshVertices() -> (vertices: [SIMD3<Float>], triangleCount: Int) { ([], 0) }
    func refreshMeshStats() {}
#endif
}

#if canImport(ARKit)
private final class ARSessionDelegateBox: NSObject, ARSessionDelegate {
    weak var owner: ARScanController?

    init(owner: ARScanController) {
        self.owner = owner
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        Task { @MainActor in
            owner?.handleFrame(frame)
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        Task { @MainActor in
            owner?.setSessionError(error.localizedDescription)
        }
    }
}

private extension simd_float4x4 {
    var translation: SIMD3<Float> {
        SIMD3(columns.3.x, columns.3.y, columns.3.z)
    }
}
#endif
