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

    struct Plane {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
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
