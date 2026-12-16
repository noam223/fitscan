import Foundation
import Observation
import SwiftUI
import simd

#if canImport(ARKit)
import ARKit
import RealityKit
#endif

/// Which sensor produced a ruler hit. Kept on every placed point so a trial can be compared later.
enum HitSource: String, Codable, Equatable {
    case planeGeometry
    case estimatedPlane
    case sceneDepth
    case smoothedSceneDepth
    case mesh
    case unknown

    var localizationKey: String {
        switch self {
        case .planeGeometry: "ruler.hit.plane"
        case .estimatedPlane: "ruler.hit.estimated"
        case .sceneDepth: "ruler.hit.depth"
        case .smoothedSceneDepth: "ruler.hit.smoothed_depth"
        case .mesh: "ruler.hit.mesh"
        case .unknown: "ruler.hit.unknown"
        }
    }
}

/// A surface hit for the LiDAR-first ruler (position + approximate normal).
struct SurfaceHit: Equatable {
    var position: SIMD3<Float>
    /// Unit normal pointing out of the surface (toward the camera when possible).
    var normal: SIMD3<Float>
    /// True when a local mesh plane was fitted around the hit (not a bare triangle).
    var hasPlane: Bool
    /// The raycast source that produced this hit. Visual smoothing must not change it.
    var source: HitSource

#if canImport(ARKit)
    init(from transform: simd_float4x4, hasPlane: Bool, source: HitSource) {
        position = SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
        let y = SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z)
        let length = simd_length(y)
        normal = length > 1e-5 ? y / length : SIMD3(0, 1, 0)
        self.hasPlane = hasPlane
        self.source = source
    }
#endif

    init(position: SIMD3<Float>, normal: SIMD3<Float>, hasPlane: Bool, source: HitSource = .unknown) {
        self.position = position
        self.normal = normal
        self.hasPlane = hasPlane
        self.source = source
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
    /// Motion or no tracking yet. A white wall's "not enough features" does not set this —
    /// LiDAR depth is still valid there, so the ruler may place points.
    private(set) var rulerPlacementBlocked = true
    /// ARKit reports the device moved too fast for tracking to stay reliable.
    private(set) var cameraMovedTooFast = false
    /// Latest ARKit tracking label for the calibration log (`normal`, `excessiveMotion`, …).
    private(set) var trackingStateLabel = "unavailable"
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

        // LiDAR mesh is the ruler surface. Classification is used when this OS build has it.
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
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
        rulerPlacementBlocked = true
        cameraMovedTooFast = false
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

    func raycastSurface(at viewPoint: CGPoint?) -> SIMD3<Float>? {
        raycastSurfaceHit(at: viewPoint)?.position
    }

    /// Indoor sanity: never trust hits farther than this from the camera (metres).
    static let maxHitDistanceMeters: Float = 8
    /// A LiDAR plane replaces the mesh hit only when it lies on that same face.
    static let planeAgreementMeters: Float = 0.03
    /// Ignore a mesh hit this much farther than the depth sample: the near wall has no
    /// triangles yet and the ray reached another face. Depth noise on the same wall is smaller.
    static let meshFartherToleranceMeters: Float = 0.20
    /// Screen offset (points) of the extra depth samples used to estimate the surface normal.
    static let normalSampleOffsetPoints: CGFloat = 24

    /// Ruler hit. A detected plane is the surface Measure locks to: one mesh triangle often
    /// sits 2–4 cm in front of that plane, and flipping between them is the reticle jump.
    /// The full mesh walk runs only when no plane is available. Raw depth is the last resort.
    func raycastSurfaceHit(at viewPoint: CGPoint?) -> SurfaceHit? {
        guard let arView, isRunning, let frame = arView.session.currentFrame else { return nil }
        let point = viewPoint ?? CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        let depthHit = depthSurfaceHit(at: point, in: arView, frame: frame)

        if let plane = raycastPlaneHit(at: point, targets: [.existingPlaneGeometry], alignments: [.any]),
           !meshIsFartherFace(plane, than: depthHit) {
            rememberPlane(plane)
            return plane
        }
        if let held = heldPlaneHit(through: point, in: arView) {
            return held
        }
        if let meshHit = raycastMeshSurfaceHit(at: point), !meshIsFartherFace(meshHit, than: depthHit) {
            return meshHit
        }
        return depthHit
    }

    /// A plane hit from the last quarter-second, reused when one frame misses the plane
    /// and would otherwise fall through to a noisy depth pixel.
    private var recentPlaneHit: SurfaceHit?
    private var recentPlaneAt: Date?

    private func rememberPlane(_ hit: SurfaceHit) {
        recentPlaneHit = hit
        recentPlaneAt = Date()
    }

    private func heldPlaneHit(through point: CGPoint, in arView: ARView) -> SurfaceHit? {
        guard let recentPlaneHit, let recentPlaneAt,
              Date().timeIntervalSince(recentPlaneAt) < 0.25,
              let ray = arView.ray(through: point)
        else { return nil }
        let toHit = recentPlaneHit.position - ray.origin
        let length = simd_length(toHit)
        guard length > 0.05 else { return nil }
        let alignment = simd_dot(simd_normalize(ray.direction), toHit / length)
        guard alignment > 0.995 else { return nil }
        return recentPlaneHit
    }

    /// True when the mesh triangle is a face behind the depth sample, not the wall being aimed at.
    private func meshIsFartherFace(_ mesh: SurfaceHit, than depth: SurfaceHit?) -> Bool {
        guard let depth, let camera = cameraWorldPosition else { return false }
        let meshDistance = simd_distance(mesh.position, camera)
        let depthDistance = simd_distance(depth.position, camera)
        return meshDistance > depthDistance + Self.meshFartherToleranceMeters
    }

    private func depthSurfaceHit(at point: CGPoint, in arView: ARView, frame: ARFrame) -> SurfaceHit? {
        guard let center = depthWorldPoint(at: point, in: arView, frame: frame) else { return nil }
        let camera = frame.camera.transform.translation
        let toCamera = camera - center
        var normal = simd_length(toCamera) > 1e-6 ? simd_normalize(toCamera) : SIMD3<Float>(0, 0, 1)

        let offset = Self.normalSampleOffsetPoints
        if let right = depthWorldPoint(at: CGPoint(x: point.x + offset, y: point.y), in: arView, frame: frame),
           let down = depthWorldPoint(at: CGPoint(x: point.x, y: point.y + offset), in: arView, frame: frame) {
            let cross = simd_cross(right - center, down - center)
            if simd_length(cross) > 1e-8 {
                var unit = simd_normalize(cross)
                if simd_dot(unit, toCamera) < 0 { unit = -unit }
                normal = unit
            }
        }
        return SurfaceHit(position: center, normal: normal, hasPlane: false, source: depthSource(in: frame))
    }

    /// World point under a view point from the LiDAR depth map (median of a small patch).
    private func depthWorldPoint(at point: CGPoint, in arView: ARView, frame: ARFrame) -> SIMD3<Float>? {
        guard let depthData = frame.smoothedSceneDepth ?? frame.sceneDepth,
              let ray = arView.ray(through: point)
        else { return nil }
        let viewSize = arView.bounds.size
        guard viewSize.width > 1, viewSize.height > 1 else { return nil }

        let orientation = arView.window?.windowScene?.interfaceOrientation ?? .portrait
        let viewToImage = frame.displayTransform(for: orientation, viewportSize: viewSize).inverted()
        let normalized = CGPoint(x: point.x / viewSize.width, y: point.y / viewSize.height)
            .applying(viewToImage)
        guard (0...1).contains(normalized.x), (0...1).contains(normalized.y),
              let depth = Self.medianDepth(depthData, at: normalized)
        else { return nil }

        // Depth is along the camera's forward axis, not along the ray.
        let column = frame.camera.transform.columns.2
        let forward = -SIMD3<Float>(column.x, column.y, column.z)
        let direction = simd_normalize(ray.direction)
        let cosine = simd_dot(direction, forward)
        guard cosine > 0.2 else { return nil }
        let distance = depth / cosine
        guard RulerGeometry.isHitInRange(distanceFromCamera: distance, maxMeters: Self.maxHitDistanceMeters) else {
            return nil
        }
        return ray.origin + direction * distance
    }

    /// Median depth (metres) under the reticle. Prefers a tight medium/high-confidence patch.
    /// White walls often report only low confidence, so those samples are used when the
    /// confident patch is too thin — otherwise the ruler refuses to start.
    private static func medianDepth(_ data: ARDepthData, at normalized: CGPoint) -> Float? {
        let depthMap = data.depthMap
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        guard let depthBase = CVPixelBufferGetBaseAddress(depthMap) else { return nil }
        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        let depthRowBytes = CVPixelBufferGetBytesPerRow(depthMap)

        let confidenceMap = data.confidenceMap
        if let confidenceMap { CVPixelBufferLockBaseAddress(confidenceMap, .readOnly) }
        defer { if let confidenceMap { CVPixelBufferUnlockBaseAddress(confidenceMap, .readOnly) } }
        let confidenceBase = confidenceMap.flatMap { CVPixelBufferGetBaseAddress($0) }
        let confidenceRowBytes = confidenceMap.map { CVPixelBufferGetBytesPerRow($0) } ?? 0
        let medium = UInt8(ARConfidenceLevel.medium.rawValue)

        let cx = min(width - 1, max(0, Int(normalized.x * CGFloat(width))))
        let cy = min(height - 1, max(0, Int(normalized.y * CGFloat(height))))
        let radius = 4
        var confident: [Float] = []
        var any: [Float] = []
        confident.reserveCapacity(25)
        any.reserveCapacity(81)

        for y in max(0, cy - radius)...min(height - 1, cy + radius) {
            let depthRow = depthBase.advanced(by: y * depthRowBytes).assumingMemoryBound(to: Float32.self)
            let confidenceRow = confidenceBase?
                .advanced(by: y * confidenceRowBytes)
                .assumingMemoryBound(to: UInt8.self)
            for x in max(0, cx - radius)...min(width - 1, cx + radius) {
                let value = depthRow[x]
                guard value.isFinite, value > 0.05 else { continue }
                any.append(value)
                let confidence = confidenceRow?[x] ?? medium
                let nearCenter = abs(x - cx) <= 2 && abs(y - cy) <= 2
                if nearCenter, confidence >= medium {
                    confident.append(value)
                }
            }
        }
        if confident.count >= 5 { return Self.median(confident) }
        guard any.count >= 5 else { return nil }
        return Self.median(any)
    }

    private static func median(_ samples: [Float]) -> Float {
        let sorted = samples.sorted()
        return sorted[sorted.count / 2]
    }

    private func depthSource(in frame: ARFrame) -> HitSource {
        frame.smoothedSceneDepth != nil ? .smoothedSceneDepth : .sceneDepth
    }

    private static func hitSource(for target: ARRaycastQuery.Target) -> HitSource {
        switch target {
        case .existingPlaneGeometry, .existingPlaneInfinite:
            return .planeGeometry
        case .estimatedPlane:
            return .estimatedPlane
        @unknown default:
            return .unknown
        }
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
                        hasPlane: target == .existingPlaneGeometry || target == .existingPlaneInfinite,
                        source: Self.hitSource(for: target)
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
        return SurfaceHit(position: bestPoint, normal: bestNormal, hasPlane: false, source: .mesh)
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
            cameraMovedTooFast = false
            trackingStateLabel = "unavailable"
            trackingHint = String(localized: "scan.tracking.initializing")
            triangleCount = 0
            return
        }
        switch frame.camera.trackingState {
        case .normal:
            trackingHint = nil
            trackingStateLabel = "normal"
            rulerPlacementBlocked = false
            cameraMovedTooFast = false
        case .limited(.excessiveMotion):
            trackingHint = String(localized: "scan.tracking.motion")
            trackingStateLabel = "excessiveMotion"
            rulerPlacementBlocked = true
            cameraMovedTooFast = true
        case .limited(.insufficientFeatures):
            // Blank white walls starve the camera of features. Depth is still usable.
            trackingHint = String(localized: "scan.tracking.features")
            trackingStateLabel = "insufficientFeatures"
            rulerPlacementBlocked = false
            cameraMovedTooFast = false
        case .limited(.initializing):
            trackingHint = String(localized: "scan.tracking.initializing")
            trackingStateLabel = "initializing"
            rulerPlacementBlocked = true
            cameraMovedTooFast = false
        case .limited(.relocalizing):
            trackingHint = String(localized: "scan.tracking.initializing")
            trackingStateLabel = "relocalizing"
            rulerPlacementBlocked = true
            cameraMovedTooFast = false
        case .notAvailable:
            trackingHint = String(localized: "scan.tracking.initializing")
            trackingStateLabel = "notAvailable"
            rulerPlacementBlocked = true
            cameraMovedTooFast = false
        @unknown default:
            trackingHint = String(localized: "scan.tracking.initializing")
            trackingStateLabel = "unknown"
            rulerPlacementBlocked = true
            cameraMovedTooFast = false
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
