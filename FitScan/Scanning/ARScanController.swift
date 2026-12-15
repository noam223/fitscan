import Foundation
import Observation
import SwiftUI
import simd

#if canImport(ARKit)
import ARKit
import RealityKit
#endif

/// A surface hit for the LiDAR-first ruler (position + approximate normal).
struct SurfaceHit: Equatable {
    var position: SIMD3<Float>
    /// Unit normal pointing out of the surface (toward the camera when possible).
    var normal: SIMD3<Float>
    /// True when a local mesh plane was fitted around the hit (not a bare triangle).
    var hasPlane: Bool

#if canImport(ARKit)
    init(from transform: simd_float4x4, hasPlane: Bool) {
        position = SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
        let y = SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z)
        let length = simd_length(y)
        normal = length > 1e-5 ? y / length : SIMD3(0, 1, 0)
        self.hasPlane = hasPlane
    }
#endif

    init(position: SIMD3<Float>, normal: SIMD3<Float>, hasPlane: Bool) {
        self.position = position
        self.normal = normal
        self.hasPlane = hasPlane
    }
}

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

    /// True once `ARContainerView` has handed over the live AR view.
    var hasAttachedView: Bool { arView != nil }

    /// Exposed for world-space ruler overlays (cylinder tape / surface cursor).
    var attachedARView: ARView? { arView }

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

        // LiDAR mesh is the Ruler source of truth; H+V planes remain for wall-scan only.
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }

        let box = ARSessionDelegateBox(onFailure: onFailure)
        sessionDelegateBox = box
        arView.session.delegate = box
        arView.environment.sceneUnderstanding.options.insert(.occlusion)
        // Mesh wireframe is owned exclusively by `ARContainerView.showMeshOverlay`
        // so Ruler can stay clean while Scan still shows triangles.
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

    /// AR view pixel size — used to map `projectToView` into SwiftUI overlay space.
    var viewSize: CGSize? {
        guard let arView, arView.bounds.width > 1, arView.bounds.height > 1 else { return nil }
        return arView.bounds.size
    }

    /// Center reticle in AR view coordinates (used when marking via the button).
    var reticlePoint: CGPoint? {
        guard let arView else { return nil }
        return CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
    }

    /// Wall-scan mark: ARKit vertical planes first, then any plane, then LiDAR mesh.
    /// Unchanged for this pass — Ruler uses `raycastSurfaceHit` (mesh-only) instead.
    func raycastWorldPosition(at viewPoint: CGPoint?) -> SIMD3<Float>? {
        if let hit = raycastPlaneHit(
            at: viewPoint,
            targets: [.existingPlaneGeometry, .existingPlaneInfinite, .estimatedPlane],
            alignments: [.vertical]
        ) {
            return hit.position
        }
        if let hit = raycastPlaneHit(
            at: viewPoint,
            targets: [.existingPlaneGeometry, .existingPlaneInfinite, .estimatedPlane],
            alignments: [.any]
        ) {
            return hit.position
        }
        return raycastMeshSurfaceHit(at: viewPoint)?.position
    }

    /// Ruler / calibration hits — LiDAR mesh triangle, refined with a local mesh plane.
    func raycastSurface(at viewPoint: CGPoint?) -> SIMD3<Float>? {
        raycastSurfaceHit(at: viewPoint)?.position
    }

    /// Indoor sanity: never trust hits farther than this from the camera (metres).
    static let maxHitDistanceMeters: Float = 8
    /// Neighborhood radius for PCA plane fit around a mesh hit (metres).
    static let localPlaneRadiusMeters: Float = 0.08

    /// LiDAR-first Ruler hit: mesh ray → local plane fit for normal + micro-stable position.
    func raycastSurfaceHit(at viewPoint: CGPoint?) -> SurfaceHit? {
        guard let raw = raycastMeshSurfaceHit(at: viewPoint) else { return nil }
        let nearby = nearbyMeshVertices(around: raw.position, radius: Self.localPlaneRadiusMeters)
        return RulerGeometry.refineMeshHit(
            position: raw.position,
            triangleNormal: raw.normal,
            nearbyPoints: nearby,
            camera: cameraWorldPosition
        )
    }

    private func raycastPlaneHit(
        at viewPoint: CGPoint?,
        targets: [ARRaycastQuery.Target],
        alignments: [ARRaycastQuery.TargetAlignment]
    ) -> SurfaceHit? {
        guard let arView, isRunning else { return nil }
        let point = viewPoint ?? CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        let camera = cameraWorldPosition

        for target in targets {
            for alignment in alignments {
                for result in arView.raycast(from: point, allowing: target, alignment: alignment) {
                    let hit = SurfaceHit(
                        from: result.worldTransform,
                        hasPlane: target == .existingPlaneGeometry || target == .existingPlaneInfinite
                    )
                    if let camera, simd_distance(hit.position, camera) > Self.maxHitDistanceMeters {
                        continue
                    }
                    return hit
                }
            }
        }
        return nil
    }

    /// Closest LiDAR mesh triangle along the camera ray.
    private func raycastMeshSurfaceHit(at viewPoint: CGPoint?) -> SurfaceHit? {
        guard let arView, isRunning,
              let frame = arView.session.currentFrame,
              let ray = cameraRay(at: viewPoint)
        else { return nil }

        let origin = ray.origin
        let direction = simd_normalize(ray.direction)
        var bestT: Float = .greatestFiniteMagnitude
        var bestPoint: SIMD3<Float>?
        var bestNormal: SIMD3<Float> = SIMD3(0, 1, 0)

        for case let mesh as ARMeshAnchor in frame.anchors {
            let geometry = mesh.geometry
            let vertices = geometry.vertices
            let faces = geometry.faces
            let transform = mesh.transform
            let indexCountPerFace = faces.indexCountPerPrimitive
            guard indexCountPerFace == 3 else { continue }

            let faceCount = faces.count
            let indexBuffer = faces.buffer.contents()
            let bytesPerIndex = faces.bytesPerIndex

            for faceIndex in 0..<faceCount {
                let base = faceIndex * indexCountPerFace * bytesPerIndex
                func vertexIndex(_ offset: Int) -> Int {
                    let ptr = indexBuffer.advanced(by: base + offset * bytesPerIndex)
                    if bytesPerIndex == 2 {
                        return Int(ptr.assumingMemoryBound(to: UInt16.self).pointee)
                    }
                    return Int(ptr.assumingMemoryBound(to: UInt32.self).pointee)
                }
                let i0 = vertexIndex(0), i1 = vertexIndex(1), i2 = vertexIndex(2)
                func world(_ index: Int) -> SIMD3<Float> {
                    let v = Self.vertex(at: index, from: vertices)
                    let w = transform * SIMD4<Float>(v.x, v.y, v.z, 1)
                    return SIMD3(w.x, w.y, w.z)
                }
                let a = world(i0), b = world(i1), c = world(i2)
                if let t = Self.rayTriangleIntersection(origin: origin, direction: direction,
                                                        a: a, b: b, c: c),
                   t > 0.05, t < Self.maxHitDistanceMeters, t < bestT {
                    bestT = t
                    bestPoint = origin + direction * t
                    let n = simd_cross(b - a, c - a)
                    let len = simd_length(n)
                    if len > 1e-6 {
                        var unit = n / len
                        if simd_dot(unit, -direction) < 0 { unit = -unit }
                        bestNormal = unit
                    }
                }
            }
        }
        guard let bestPoint else { return nil }
        return SurfaceHit(position: bestPoint, normal: bestNormal, hasPlane: false)
    }

    /// World-space mesh vertices within `radius` of `center` (for local PCA plane fit).
    private func nearbyMeshVertices(around center: SIMD3<Float>, radius: Float) -> [SIMD3<Float>] {
        guard let frame = arView?.session.currentFrame else { return [] }
        let radiusSq = radius * radius
        var points: [SIMD3<Float>] = []
        points.reserveCapacity(64)

        for case let mesh as ARMeshAnchor in frame.anchors {
            let source = mesh.geometry.vertices
            let transform = mesh.transform
            for index in 0..<source.count {
                let local = Self.vertex(at: index, from: source)
                let world4 = transform * SIMD4<Float>(local.x, local.y, local.z, 1)
                let world = SIMD3<Float>(world4.x, world4.y, world4.z)
                let delta = world - center
                if simd_dot(delta, delta) <= radiusSq {
                    points.append(world)
                }
            }
        }
        return points
    }

    /// Möller–Trumbore; returns distance along the ray or nil.
    private static func rayTriangleIntersection(
        origin: SIMD3<Float>,
        direction: SIMD3<Float>,
        a: SIMD3<Float>,
        b: SIMD3<Float>,
        c: SIMD3<Float>
    ) -> Float? {
        let edge1 = b - a
        let edge2 = c - a
        let pvec = simd_cross(direction, edge2)
        let det = simd_dot(edge1, pvec)
        guard abs(det) > 1e-6 else { return nil }
        let invDet = 1 / det
        let tvec = origin - a
        let u = simd_dot(tvec, pvec) * invDet
        guard u >= 0, u <= 1 else { return nil }
        let qvec = simd_cross(tvec, edge1)
        let v = simd_dot(direction, qvec) * invDet
        guard v >= 0, u + v <= 1 else { return nil }
        let t = simd_dot(edge2, qvec) * invDet
        return t > 0 ? t : nil
    }

    /// Camera ray through the reticle or tap. The estimator intersects it with the fitted wall
    /// plane, so a corner's depth never depends on what the raycast happened to hit.
    func cameraRay(at viewPoint: CGPoint?) -> CornerRay? {
        guard let arView, isRunning else { return nil }
        let point = viewPoint ?? CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        guard let ray = arView.ray(through: point) else { return nil }
        return CornerRay(origin: ray.origin, direction: ray.direction)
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
    var hasAttachedView: Bool { false }
    var cameraWorldPosition: SIMD3<Float>? { nil }
    var reticlePoint: CGPoint? { nil }
    var viewSize: CGSize? { nil }

    func start(onFailure: @escaping (String) -> Void) {
        onFailure(String(localized: "scan.no_lidar.message"))
    }

    func stop() {}
    func raycastWorldPosition(at viewPoint: CGPoint?) -> SIMD3<Float>? { nil }
    func raycastSurface(at viewPoint: CGPoint?) -> SIMD3<Float>? { nil }
    func raycastSurfaceHit(at viewPoint: CGPoint?) -> SurfaceHit? { nil }
    func cameraRay(at viewPoint: CGPoint?) -> CornerRay? { nil }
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
