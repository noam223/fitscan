import Foundation
import simd

struct Plane3D: Equatable {
    /// Unit normal.
    var normal: SIMD3<Float>
    /// A point on the plane.
    var point: SIMD3<Float>

    func signedDistance(_ p: SIMD3<Float>) -> Float {
        simd_dot(normal, p - point)
    }

    func project(_ p: SIMD3<Float>) -> SIMD3<Float> {
        p - normal * signedDistance(p)
    }
}

struct WallFrame: Equatable {
    /// Origin at left edge, on the fitted plane (approx floor-relative height of left mark).
    var origin: SIMD3<Float>
    /// Horizontal axis along the wall (unit), left → right.
    var xAxis: SIMD3<Float>
    /// World up (unit).
    var yAxis: SIMD3<Float>
    /// Outward / toward camera-ish wall normal (unit).
    var zAxis: SIMD3<Float>
    var plane: Plane3D
    var widthMeters: Float
}

enum MeshGeometry {
    static let metersToMm: Float = 1000

    /// PCA / covariance plane fit. Returns nil if too few points or degenerate.
    static func fitPlane(points: [SIMD3<Float>]) -> (plane: Plane3D, rmsMeters: Float)? {
        guard points.count >= 12 else { return nil }

        var centroid = SIMD3<Float>.zero
        for p in points { centroid += p }
        centroid /= Float(points.count)

        var xx: Float = 0, xy: Float = 0, xz: Float = 0
        var yy: Float = 0, yz: Float = 0, zz: Float = 0
        for p in points {
            let d = p - centroid
            xx += d.x * d.x
            xy += d.x * d.y
            xz += d.x * d.z
            yy += d.y * d.y
            yz += d.y * d.z
            zz += d.z * d.z
        }

        // Analytical eigenvector for smallest eigenvalue of 3×3 covariance (Jacobi-lite via cross products).
        let normal = smallestEigenvector(
            xx: xx, xy: xy, xz: xz,
            yy: yy, yz: yz, zz: zz
        )
        guard simd_length(normal) > 1e-6 else { return nil }
        let n = simd_normalize(normal)

        var sumSq: Float = 0
        for p in points {
            let dist = simd_dot(n, p - centroid)
            sumSq += dist * dist
        }
        let rms = sqrt(sumSq / Float(points.count))
        return (Plane3D(normal: n, point: centroid), rms)
    }

    /// Build a gravity-aligned wall frame from left/right hits and a fitted plane.
    static func makeWallFrame(
        left: SIMD3<Float>,
        right: SIMD3<Float>,
        plane: Plane3D
    ) -> WallFrame? {
        let up = SIMD3<Float>(0, 1, 0)
        var normal = plane.normal
        // Prefer normal pointing roughly opposite to (right-left)×up so it faces the room.
        let span = right - left
        let tentative = simd_cross(up, span)
        if simd_dot(normal, tentative) < 0 {
            normal = -normal
        }
        normal = simd_normalize(normal)

        // Horizontal axis: project left→right onto plane, then flatten to horizontal.
        let projectedRight = plane.project(right)
        let projectedLeft = plane.project(left)
        var x = projectedRight - projectedLeft
        x.y = 0
        var width = simd_length(x)
        if width <= 0.05 {
            // Nearly vertical span in world XZ after flatten — use full projected span.
            x = projectedRight - projectedLeft
            width = simd_length(x)
            guard width > 0.05 else { return nil }
        }
        x = simd_normalize(x)

        // Re-orthogonalize normal against horizontal-ish x and up.
        var z = simd_cross(x, up)
        if simd_length(z) < 1e-4 {
            z = normal
            x = simd_normalize(simd_cross(up, z))
            width = simd_length(SIMD3(projectedRight.x - projectedLeft.x, 0, projectedRight.z - projectedLeft.z))
            guard width > 0.05 else { return nil }
        } else {
            z = simd_normalize(z)
            if simd_dot(z, normal) < 0 { z = -z }
            if abs(simd_dot(z, normal)) < 0.5 {
                z = normal
                x = simd_normalize(simd_cross(up, z))
            }
        }

        let widthFinal = abs(simd_dot(projectedRight - projectedLeft, x))
        guard widthFinal > 0.05 else { return nil }

        return WallFrame(
            origin: projectedLeft,
            xAxis: x,
            yAxis: up,
            zAxis: z,
            plane: Plane3D(normal: z, point: projectedLeft),
            widthMeters: widthFinal
        )
    }

    /// Points that lie in the wall strip between left/right (with margin) and near the plane.
    static func filterWallStrip(
        vertices: [SIMD3<Float>],
        frame: WallFrame,
        planeToleranceMeters: Float = 0.08,
        xMarginMeters: Float = 0.02,
        minY: Float? = nil,
        maxY: Float? = nil
    ) -> [SIMD3<Float>] {
        vertices.filter { p in
            let local = toLocal(p, frame: frame)
            guard local.x >= -xMarginMeters,
                  local.x <= frame.widthMeters + xMarginMeters,
                  abs(local.z) <= planeToleranceMeters
            else { return false }
            if let minY, local.y < minY { return false }
            if let maxY, local.y > maxY { return false }
            return true
        }
    }

    static func toLocal(_ world: SIMD3<Float>, frame: WallFrame) -> SIMD3<Float> {
        let d = world - frame.origin
        return SIMD3(
            simd_dot(d, frame.xAxis),
            simd_dot(d, frame.yAxis),
            simd_dot(d, frame.zAxis)
        )
    }

    static func heightExtentMeters(strip: [SIMD3<Float>], frame: WallFrame) -> (minY: Float, maxY: Float)? {
        guard !strip.isEmpty else { return nil }
        var minY = Float.greatestFiniteMagnitude
        var maxY = -Float.greatestFiniteMagnitude
        for p in strip {
            let y = toLocal(p, frame: frame).y
            minY = min(minY, y)
            maxY = max(maxY, y)
        }
        guard maxY - minY > 0.3 else { return nil }
        return (minY, maxY)
    }

    // MARK: - Eigenhelper

    /// Smallest eigenvector of symmetric 3×3 via characteristic cubic — stable enough for mesh noise.
    private static func smallestEigenvector(
        xx: Float, xy: Float, xz: Float,
        yy: Float, yz: Float, zz: Float
    ) -> SIMD3<Float> {
        // Try three cross-product candidates from (C − λI) rows with λ ≈ 0 after shifting.
        // Use power iteration on adjugate-like approach: find null space of covariance.
        let c0 = SIMD3<Float>(xx, xy, xz)
        let c1 = SIMD3<Float>(xy, yy, yz)
        let c2 = SIMD3<Float>(xz, yz, zz)

        let v0 = simd_cross(c0, c1)
        let v1 = simd_cross(c1, c2)
        let v2 = simd_cross(c2, c0)
        let candidates = [v0, v1, v2]
        let best = candidates.max(by: { simd_length($0) < simd_length($1) }) ?? SIMD3<Float>(0, 0, 1)

        if simd_length(best) > 1e-8 {
            return best
        }
        // Degenerate horizontal wall fallback
        return SIMD3<Float>(0, 0, 1)
    }
}
