import Foundation
import simd

#if canImport(ARKit) && canImport(RealityKit)
import ARKit
import RealityKit
import UIKit

/// World-space Measure/MeasureWithAR visuals: cylinder tape + sphere markers + surface ring.
/// Drawing in RealityKit (not a 2D screen overlay) keeps the line locked to the points.
@MainActor
final class RulerWorldRenderer {
    private weak var arView: ARView?
    private var root: AnchorEntity?
    private var pointAEntity: ModelEntity?
    private var pointBEntity: ModelEntity?
    private var lineEntity: ModelEntity?
    private var previewLineEntity: ModelEntity?
    private var cursorEntity: Entity?

    private static let markerRadius: Float = 0.006
    private static let lineRadius: Float = 0.0025
    private static let cursorOuter: Float = 0.028
    private static let cursorInner: Float = 0.022
    private static let cursorDot: Float = 0.004

    func attach(to arView: ARView) {
        if self.arView === arView, root != nil { return }
        clear()
        self.arView = arView
        let anchor = AnchorEntity(world: .zero)
        arView.scene.addAnchor(anchor)
        root = anchor
    }

    func clear() {
        if let root, let arView {
            arView.scene.removeAnchor(root)
        }
        root = nil
        pointAEntity = nil
        pointBEntity = nil
        lineEntity = nil
        previewLineEntity = nil
        cursorEntity = nil
        arView = nil
    }

    /// Syncs 3D entities to the current ruler state. Call every live-tracking frame.
    func update(
        pointA: SIMD3<Float>?,
        pointB: SIMD3<Float>?,
        live: SurfaceHit?,
        showLivePreview: Bool
    ) {
        guard let root else { return }

        updateMarker(existing: &pointAEntity, parent: root, position: pointA, color: .white)
        updateMarker(existing: &pointBEntity, parent: root, position: pointB, color: .white)

        if let pointA, let pointB, simd_distance(pointA, pointB) > 1e-4 {
            ensureLine(&lineEntity, parent: root, color: .white)
            if let lineEntity {
                applyLineTransform(lineEntity, from: pointA, to: pointB)
                lineEntity.isEnabled = true
            }
            previewLineEntity?.isEnabled = false
        } else if showLivePreview, let pointA, let live,
                  simd_distance(pointA, live.position) > 1e-4 {
            ensureLine(&previewLineEntity, parent: root, color: .white)
            if let previewLineEntity {
                applyLineTransform(previewLineEntity, from: pointA, to: live.position)
                previewLineEntity.isEnabled = true
            }
            lineEntity?.isEnabled = false
        } else {
            lineEntity?.isEnabled = false
            previewLineEntity?.isEnabled = false
        }

        // Surface ring sits on the live hit so placement matches the preview (MeasureWithAR).
        if let live, pointB == nil {
            ensureCursor(parent: root)
            cursorEntity?.isEnabled = true
            cursorEntity?.transform.matrix = planeTransform(at: live.position, normal: live.normal)
        } else {
            cursorEntity?.isEnabled = false
        }
    }

    private func updateMarker(
        existing: inout ModelEntity?,
        parent: AnchorEntity,
        position: SIMD3<Float>?,
        color: UIColor
    ) {
        guard let position else {
            existing?.isEnabled = false
            return
        }
        if existing == nil {
            let mesh = MeshResource.generateSphere(radius: Self.markerRadius)
            let entity = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])
            parent.addChild(entity)
            existing = entity
        }
        existing?.isEnabled = true
        existing?.position = position
    }

    private func ensureLine(_ entity: inout ModelEntity?, parent: AnchorEntity, color: UIColor) {
        guard entity == nil else { return }
        // Box (not generateCylinder) keeps iOS 17 deployment; scaled along Y like MeasureWithAR.
        let diameter = Self.lineRadius * 2
        let mesh = MeshResource.generateBox(size: SIMD3(diameter, 1, diameter), cornerRadius: Self.lineRadius)
        let line = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])
        parent.addChild(line)
        entity = line
    }

    private func ensureCursor(parent: AnchorEntity) {
        guard cursorEntity == nil else { return }
        let container = Entity()
        let ring = ModelEntity(
            mesh: Self.ringMesh,
            materials: [UnlitMaterial(color: .white)]
        )
        let dot = ModelEntity(
            mesh: .generateSphere(radius: Self.cursorDot),
            materials: [UnlitMaterial(color: .systemYellow)]
        )
        container.addChild(ring)
        container.addChild(dot)
        parent.addChild(container)
        cursorEntity = container
    }

    /// Unit cylinder along +Y, stretched and oriented between two world points.
    private func applyLineTransform(_ entity: ModelEntity, from start: SIMD3<Float>, to end: SIMD3<Float>) {
        let delta = end - start
        let length = simd_length(delta)
        guard length > 1e-5 else {
            entity.isEnabled = false
            return
        }
        entity.position = (start + end) / 2
        entity.orientation = simd_quatf(from: SIMD3(0, 1, 0), to: delta / length)
        entity.scale = SIMD3(1, length, 1)
    }

    private func planeTransform(at position: SIMD3<Float>, normal: SIMD3<Float>) -> simd_float4x4 {
        let n = simd_length(normal) > 1e-5 ? simd_normalize(normal) : SIMD3(0, 1, 0)
        var transform = simd_float4x4(simd_quatf(from: SIMD3(0, 1, 0), to: n))
        transform.columns.3 = SIMD4(position.x, position.y, position.z, 1)
        return transform
    }

    private static let ringMesh: MeshResource = makeRingMesh(
        innerRadius: cursorInner,
        outerRadius: cursorOuter,
        segments: 48
    )

    private static func makeRingMesh(innerRadius: Float, outerRadius: Float, segments: Int) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        for i in 0...segments {
            let theta = Float(i) / Float(segments) * 2 * .pi
            let cosT = cos(theta)
            let sinT = sin(theta)
            positions.append(SIMD3(cosT * outerRadius, 0, sinT * outerRadius))
            positions.append(SIMD3(cosT * innerRadius, 0, sinT * innerRadius))
            normals.append(SIMD3(0, 1, 0))
            normals.append(SIMD3(0, 1, 0))
        }
        for i in 0..<segments {
            let base = UInt32(i * 2)
            indices.append(contentsOf: [base, base + 1, base + 2])
            indices.append(contentsOf: [base + 1, base + 3, base + 2])
        }

        var descriptor = MeshDescriptor(name: "rulerCursorRing")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        return (try? .generate(from: [descriptor]))
            ?? .generatePlane(width: outerRadius * 2, depth: outerRadius * 2)
    }
}
#else
@MainActor
final class RulerWorldRenderer {
    func attach(to arView: Any) {}
    func clear() {}
    func update(
        pointA: SIMD3<Float>?,
        pointB: SIMD3<Float>?,
        live: SurfaceHit?,
        showLivePreview: Bool
    ) {}
}
#endif
