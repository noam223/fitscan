import Foundation
import simd

/// Pure helpers ported from MeasureWithAR (plane snap + cursor smoothing) and
/// TBXark/Ruler (stable placement once a surface is locked).
enum RulerGeometry {
    /// How far (m) a second hit may drift from the first plane before we refuse to snap.
    static let planeSnapTolerance: Float = 0.12
    /// Per-frame blend toward a new hit — lower is steadier, higher more responsive.
    static let smoothingFactor: Float = 0.25
    /// Above this jump (m) we abandon smoothing and jump straight to the new pose.
    static let smoothingSnapThreshold: Float = 0.05
    /// Max spread (m) among recent samples before we distrust the median lock.
    static let sampleStability: Float = 0.015

    struct Plane {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    /// Always projects onto the plane (no tolerance gate) — used to lock a finished segment.
    static func projectOntoPlane(_ point: SIMD3<Float>, plane: Plane) -> SIMD3<Float> {
        let unit = normalizeSafe(plane.normal)
        let offset = simd_dot(point - plane.position, unit)
        return point - offset * unit
    }

    /// True when `hitNormal` faces the same way as `plane` (same wall/floor).
    /// Uses a *signed* dot so opposite parallel walls (dot ≈ -1) are not treated as same.
    static func isSameSurface(hitNormal: SIMD3<Float>, plane: Plane, minAlignment: Float = 0.9) -> Bool {
        simd_dot(normalizeSafe(hitNormal), normalizeSafe(plane.normal)) >= minAlignment
    }

    /// Projects onto `plane` only for same-surface hits within `planeSnapTolerance`.
    /// Opposite/perpendicular walls (room width) are left alone so the tape doesn't collapse.
    static func snapToPlaneIfSameSurface(
        _ point: SIMD3<Float>,
        hitNormal: SIMD3<Float>,
        plane: Plane
    ) -> SIMD3<Float>? {
        guard isSameSurface(hitNormal: hitNormal, plane: plane) else { return nil }
        let unit = normalizeSafe(plane.normal)
        let offset = simd_dot(point - plane.position, unit)
        // Far along the normal ⇒ a different parallel face (or deep miss), not micro-noise.
        guard abs(offset) < planeSnapTolerance else { return nil }
        guard abs(offset) > .ulpOfOne else { return point }
        return point - offset * unit
    }

    /// Projects `point` onto `plane` when the offset is within `planeSnapTolerance`.
    /// Returns the original point when already on-plane or too far to trust.
    static func snapToPlane(_ point: SIMD3<Float>, plane: Plane) -> SIMD3<Float> {
        let unit = normalizeSafe(plane.normal)
        let offset = simd_dot(point - plane.position, unit)
        guard abs(offset) > .ulpOfOne, abs(offset) < planeSnapTolerance else {
            return point
        }
        return point - offset * unit
    }

    /// Component-wise median — same idea as TBXark FocusSquare averaging, but robust to outliers.
    static func medianPosition(_ points: [SIMD3<Float>]) -> SIMD3<Float>? {
        guard !points.isEmpty else { return nil }
        let xs = points.map(\.x).sorted()
        let ys = points.map(\.y).sorted()
        let zs = points.map(\.z).sorted()
        let mid = points.count / 2
        if points.count % 2 == 0 {
            return SIMD3(
                (xs[mid - 1] + xs[mid]) / 2,
                (ys[mid - 1] + ys[mid]) / 2,
                (zs[mid - 1] + zs[mid]) / 2
            )
        }
        return SIMD3(xs[mid], ys[mid], zs[mid])
    }

    /// True when recent samples are tight enough to trust a median lock (~1.5 cm).
    static func samplesAreStable(_ points: [SIMD3<Float>], maxSpread: Float = sampleStability) -> Bool {
        guard points.count >= 3, let median = medianPosition(points) else { return false }
        return points.allSatisfy { simd_distance($0, median) <= maxSpread }
    }

    /// Average of unit normals (renormalized).
    static func averageNormal(_ normals: [SIMD3<Float>]) -> SIMD3<Float> {
        let sum = normals.reduce(SIMD3<Float>.zero, +)
        return normalizeSafe(sum)
    }

    /// Exponentially smooths position (and normal) to kill per-frame raycast jitter,
    /// but snaps immediately on large re-aims so the live tape stays responsive.
    static func smooth(
        previous: SurfaceHit?,
        next: SurfaceHit,
        factor: Float = smoothingFactor,
        snapThreshold: Float = smoothingSnapThreshold
    ) -> SurfaceHit {
        guard let previous else { return next }

        if simd_distance(previous.position, next.position) > snapThreshold {
            return next
        }

        let position = previous.position + (next.position - previous.position) * factor
        let normal = normalizeSafe(
            previous.normal + (next.normal - previous.normal) * factor
        )
        return SurfaceHit(
            position: position,
            normal: normal,
            hasPlane: previous.hasPlane || next.hasPlane
        )
    }

    private static func normalizeSafe(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let length = simd_length(vector)
        guard length > 1e-6 else { return SIMD3(0, 1, 0) }
        return vector / length
    }
}
