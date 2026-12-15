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

    /// Plane fit that rejects deep phantom clusters (mirrors / glass reflections) and keeps the
    /// densest face nearest the camera.
    static func fitPlaneRejectingDepthOutliers(
        points: [SIMD3<Float>],
        camera: SIMD3<Float>?,
        inlierMeters: Float = 0.04
    ) -> (plane: Plane3D, rmsMeters: Float, rejectedRatio: Float)? {
        guard let seed = fitPlane(points: points) else { return nil }
        var plane = seed.plane
        if let camera, plane.signedDistance(camera) < 0 {
            plane = Plane3D(normal: -plane.normal, point: plane.point)
        }

        let distances = points.map { plane.signedDistance($0) }
        guard let faceCenter = densestDepthBand(distances, binMeters: 0.025, preferNearZero: true) else {
            return (seed.plane, seed.rmsMeters, 0)
        }

        let inliers = zip(points, distances).compactMap { point, distance -> SIMD3<Float>? in
            abs(distance - faceCenter) <= inlierMeters ? point : nil
        }
        let rejectedRatio = 1 - Float(inliers.count) / Float(max(points.count, 1))
        guard let refined = fitPlane(points: inliers.count >= 40 ? inliers : points) else {
            return (seed.plane, seed.rmsMeters, rejectedRatio)
        }

        var refinedPlane = refined.plane
        if let camera, refinedPlane.signedDistance(camera) < 0 {
            refinedPlane = Plane3D(normal: -refinedPlane.normal, point: refinedPlane.point)
        }
        return (refinedPlane, refined.rmsMeters, rejectedRatio)
    }

    /// If one corner landed through a mirror / wrong depth, snap it onto the plane of the other three.
    static func reconcileCorners(
        _ corners: WallCornerHits,
        outlierMeters: Float = 0.045
    ) -> (corners: WallCornerHits, projectedCount: Int) {
        let points = [
            corners.bottomLeft,
            corners.bottomRight,
            corners.topRight,
            corners.topLeft
        ]

        var bestIndex: Int?
        var bestPlane: Plane3D?
        var bestResidual: Float = .greatestFiniteMagnitude

        for leaveOut in 0..<4 {
            let trio = points.enumerated().compactMap { $0.offset == leaveOut ? nil : $0.element }
            guard let plane = planeFromThreePoints(trio[0], trio[1], trio[2]) else { continue }
            let residual = trio.map { abs(plane.signedDistance($0)) }.max() ?? .greatestFiniteMagnitude
            let orphan = abs(plane.signedDistance(points[leaveOut]))
            if residual < 0.02, orphan > outlierMeters, orphan < bestResidual {
                bestResidual = orphan
                bestIndex = leaveOut
                bestPlane = plane
            }
        }

        guard let index = bestIndex, let plane = bestPlane else {
            return (corners, 0)
        }

        var fixed = points
        fixed[index] = plane.project(points[index])
        return (
            WallCornerHits(
                bottomLeft: fixed[0],
                bottomRight: fixed[1],
                topRight: fixed[2],
                topLeft: fixed[3]
            ),
            1
        )
    }

    static func planeFromThreePoints(
        _ a: SIMD3<Float>,
        _ b: SIMD3<Float>,
        _ c: SIMD3<Float>
    ) -> Plane3D? {
        let normal = simd_cross(b - a, c - a)
        guard simd_length(normal) > 1e-6 else { return nil }
        return Plane3D(normal: simd_normalize(normal), point: a)
    }

    /// Mid-band mesh width inside the wall strip — cross-check against corner spans.
    static func meshWidthMeters(
        strip: [SIMD3<Float>],
        frame: WallFrame,
        bandCenterY: Float,
        bandHalfHeight: Float = 0.12
    ) -> Float? {
        let band = strip.compactMap { point -> Float? in
            let local = toLocal(point, frame: frame)
            guard abs(local.y - bandCenterY) <= bandHalfHeight, abs(local.z) <= 0.05 else { return nil }
            return local.x
        }
        guard band.count >= 20 else { return nil }
        let sorted = band.sorted()
        let low = sorted[sorted.count / 20]
        let high = sorted[(sorted.count * 19) / 20]
        let width = high - low
        return width >= 0.2 ? width : nil
    }

    /// Densest histogram bin; when `preferNearZero` is set, prefer bins closest to 0 among near-tied peaks
    /// so mirror phantoms farther along the normal lose to the real wall face.
    static func densestDepthBand(
        _ values: [Float],
        binMeters: Float,
        preferNearZero: Bool
    ) -> Float? {
        guard !values.isEmpty, binMeters > 0 else { return nil }
        var bins: [Int: (count: Int, sum: Float)] = [:]
        for value in values {
            let key = Int((value / binMeters).rounded(.down))
            let entry = bins[key] ?? (0, 0)
            bins[key] = (entry.count + 1, entry.sum + value)
        }
        guard let peakCount = bins.values.map(\.count).max() else { return nil }
        let candidates = bins.filter { $0.value.count * 2 >= peakCount }
        let best = candidates.max { lhs, rhs in
            if lhs.value.count != rhs.value.count {
                return lhs.value.count < rhs.value.count
            }
            if preferNearZero {
                let l = abs(lhs.value.sum / Float(lhs.value.count))
                let r = abs(rhs.value.sum / Float(rhs.value.count))
                return l > r
            }
            return false
        }
        guard let winner = best?.value else { return nil }
        return winner.sum / Float(winner.count)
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
