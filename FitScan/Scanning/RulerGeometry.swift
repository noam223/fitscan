import Foundation
import simd

/// Pure helpers for the LiDAR-first Ruler: local mesh plane fit, micro-snap, cursor smoothing.
enum RulerGeometry {
    /// How far (m) a second hit may drift from the first local plane before we refuse to snap.
    /// ~2 cm — micro-noise only; opposite walls stay untouched.
    static let planeSnapTolerance: Float = 0.02
    /// Per-frame blend toward a new hit — lower is steadier, higher more responsive.
    static let smoothingFactor: Float = 0.25
    /// Above this jump (m) we abandon smoothing and jump straight to the new pose.
    static let smoothingSnapThreshold: Float = 0.05
    /// Max RMS (m) for accepting a local PCA plane around a mesh hit.
    static let localPlaneMaxRmsMeters: Float = 0.012
    /// Minimum neighborhood points for a local plane fit.
    static let localPlaneMinimumPoints: Int = 6

    struct Plane {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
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

    /// Refine a raw triangle hit with a PCA plane from nearby mesh vertices.
    /// Falls back to the triangle normal when the neighborhood is too sparse or noisy.
    static func refineMeshHit(
        position: SIMD3<Float>,
        triangleNormal: SIMD3<Float>,
        nearbyPoints: [SIMD3<Float>],
        camera: SIMD3<Float>?,
        maxRmsMeters: Float = localPlaneMaxRmsMeters,
        minimumPoints: Int = localPlaneMinimumPoints
    ) -> SurfaceHit {
        let seedNormal = normalizeSafe(triangleNormal)

        guard let fitted = MeshGeometry.fitPlane(
            points: nearbyPoints,
            minimumPoints: minimumPoints
        ), fitted.rmsMeters <= maxRmsMeters else {
            return SurfaceHit(position: position, normal: seedNormal, hasPlane: false)
        }

        var plane = fitted.plane
        if let camera, plane.signedDistance(camera) < 0 {
            plane = Plane3D(normal: -plane.normal, point: plane.point)
        }

        // Keep the hit on the fitted face (kills single-triangle z-noise).
        let projected = plane.project(position)
        return SurfaceHit(position: projected, normal: plane.normal, hasPlane: true)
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
            hasPlane: previous.hasPlane || next.hasPlane
        )
    }

    private static func normalizeSafe(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let length = simd_length(vector)
        guard length > 1e-6 else { return SIMD3(0, 1, 0) }
        return vector / length
    }
}
