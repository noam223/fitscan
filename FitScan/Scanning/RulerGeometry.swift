import Foundation
import simd

/// Pure helpers for the Ruler: range gate, micro-snap, cursor smoothing.
enum RulerGeometry {
    /// How far (m) a second hit may drift from the first plane before we refuse to snap.
    /// ~2 cm — micro-noise only; opposite walls stay untouched.
    static let planeSnapTolerance: Float = 0.02
    /// Per-frame blend toward a new hit — lower is steadier, higher more responsive.
    static let smoothingFactor: Float = 0.25
    /// Above this jump (m) we abandon smoothing and jump straight to the new pose.
    static let smoothingSnapThreshold: Float = 0.05

    struct Plane {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    /// Above this camera speed the mesh can no longer be trusted, so a started tape is discarded.
    static let maxCameraSpeedMetersPerSecond: Float = 1

    /// True when the device translated too fast for a LiDAR tape to stay accurate.
    static func cameraMovedTooFast(distanceMeters: Float, dtSeconds: Float) -> Bool {
        guard dtSeconds > 0.02, dtSeconds < 0.5 else { return false }
        return distanceMeters / dtSeconds > maxCameraSpeedMetersPerSecond
    }

    /// Indoor range gate matching `ARScanController.maxHitDistanceMeters`.
    static func isHitInRange(distanceFromCamera: Float, maxMeters: Float = 8) -> Bool {
        distanceFromCamera > 0.05 && distanceFromCamera <= maxMeters
    }

    /// Distance between two world points, rounded to whole millimetres.
    static func distanceMm(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Int {
        Int((simd_distance(a, b) * MeshGeometry.metersToMm).rounded())
    }

    /// Always projects onto the plane (no tolerance gate).
    static func projectOntoPlane(_ point: SIMD3<Float>, plane: Plane) -> SIMD3<Float> {
        let unit = normalizeSafe(plane.normal)
        let offset = simd_dot(point - plane.position, unit)
        return point - offset * unit
    }

    /// Project onto the first-point local mesh plane when the offset is within micro-snap tolerance.
    /// Farther hits (e.g. opposite wall) are left alone so room-width tapes stay intact.
    static func snapToPlane(_ point: SIMD3<Float>, plane: Plane) -> SIMD3<Float> {
        let unit = normalizeSafe(plane.normal)
        let offset = simd_dot(point - plane.position, unit)
        guard abs(offset) > .ulpOfOne, abs(offset) < planeSnapTolerance else {
            return point
        }
        return point - offset * unit
    }

    /// True when `hitNormal` faces the same way as `plane` (same wall/floor). Signed, so the
    /// opposite parallel wall (dot ≈ -1) and adjoining walls (dot ≈ 0) never snap.
    static func isSameSurface(hitNormal: SIMD3<Float>, plane: Plane, minAlignment: Float = 0.9) -> Bool {
        simd_dot(normalizeSafe(hitNormal), normalizeSafe(plane.normal)) >= minAlignment
    }

    /// Exponentially smooths position (and normal) to kill per-frame mesh jitter,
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
            hasPlane: previous.hasPlane || next.hasPlane,
            source: next.source
        )
    }

    /// Component-wise median. One noisy frame cannot pull a locked point.
    static func robustPosition(_ points: [SIMD3<Float>], inlierMeters: Float = 0.04) -> SIMD3<Float>? {
        guard let seed = componentMedian(points) else { return nil }
        let inliers = points.filter { simd_distance($0, seed) <= inlierMeters }
        return componentMedian(inliers.count >= 3 ? inliers : points)
    }

    /// The source shared by the most samples. Ties keep the first one encountered.
    static func majoritySource(_ samples: [SurfaceHit]) -> HitSource {
        var counts: [HitSource: Int] = [:]
        for sample in samples {
            counts[sample.source, default: 0] += 1
        }
        return counts.max { lhs, rhs in
            if lhs.value == rhs.value { return false }
            return lhs.value < rhs.value
        }?.key ?? .unknown
    }

    private static func componentMedian(_ points: [SIMD3<Float>]) -> SIMD3<Float>? {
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

    private static func normalizeSafe(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let length = simd_length(vector)
        guard length > 1e-6 else { return SIMD3(0, 1, 0) }
        return vector / length
    }
}
