import XCTest
import simd
@testable import FitScan

final class RulerGeometryTests: XCTestCase {
    func testSnapProjectsOntoFirstPlaneWithinMicroTolerance() {
        let plane = RulerGeometry.Plane(position: SIMD3(0, 0, 0), normal: SIMD3(0, 0, 1))
        // 1 cm off the wall — should snap back to z = 0.
        let snapped = RulerGeometry.snapToPlane(SIMD3(1.2, 1.1, 0.01), plane: plane)
        XCTAssertEqual(snapped.z, 0, accuracy: 1e-5)
        XCTAssertEqual(snapped.x, 1.2, accuracy: 1e-5)
        XCTAssertEqual(snapped.y, 1.1, accuracy: 1e-5)
    }

    func testSnapLeavesDistantHitsAlone() {
        let plane = RulerGeometry.Plane(position: SIMD3(0, 0, 0), normal: SIMD3(0, 0, 1))
        // 5 cm off — beyond 2 cm micro-snap (opposite wall / different face).
        let point = SIMD3(1, 1, 0.05)
        let snapped = RulerGeometry.snapToPlane(point, plane: plane)
        XCTAssertEqual(snapped.x, point.x, accuracy: 1e-6)
        XCTAssertEqual(snapped.y, point.y, accuracy: 1e-6)
        XCTAssertEqual(snapped.z, point.z, accuracy: 1e-6)
    }

    func testSmoothBlendsSmallJitterButSnapsLargeMoves() {
        let a = SurfaceHit(position: SIMD3(0, 1, -2), normal: SIMD3(0, 0, 1), hasPlane: true)
        let jitter = SurfaceHit(position: SIMD3(0.01, 1, -2), normal: SIMD3(0, 0, 1), hasPlane: true)
        let blended = RulerGeometry.smooth(previous: a, next: jitter)
        XCTAssertEqual(blended.position.x, 0.0025, accuracy: 1e-5)

        let jump = SurfaceHit(position: SIMD3(1, 1, -2), normal: SIMD3(0, 0, 1), hasPlane: true)
        let snapped = RulerGeometry.smooth(previous: a, next: jump)
        XCTAssertEqual(snapped.position.x, 1, accuracy: 1e-6)
    }

    func testProjectOntoPlaneRemovesCentimeterBias() {
        let plane = RulerGeometry.Plane(position: SIMD3(0, 1, 0), normal: SIMD3(0, 1, 0))
        let a = RulerGeometry.projectOntoPlane(SIMD3(0.2, 1.03, -1.0), plane: plane)
        let b = RulerGeometry.projectOntoPlane(SIMD3(0.8, 0.98, -1.0), plane: plane)
        XCTAssertEqual(a.y, 1, accuracy: 1e-5)
        XCTAssertEqual(b.y, 1, accuracy: 1e-5)
        XCTAssertEqual(simd_distance(a, b), 0.6, accuracy: 1e-4)
    }

    func testRefineMeshHitFitsLocalPlaneAndProjects() {
        // Flat wall at z = 0 with a slightly noisy triangle hit.
        var nearby: [SIMD3<Float>] = []
        for x in stride(from: Float(-0.05), through: 0.05, by: 0.02) {
            for y in stride(from: Float(0.9), through: 1.1, by: 0.02) {
                nearby.append(SIMD3(x, y, 0))
            }
        }
        let camera = SIMD3<Float>(0, 1, 1)
        let refined = RulerGeometry.refineMeshHit(
            position: SIMD3(0.01, 1.0, 0.008),
            triangleNormal: SIMD3(0, 0, 1),
            nearbyPoints: nearby,
            camera: camera
        )
        XCTAssertTrue(refined.hasPlane)
        XCTAssertEqual(refined.position.z, 0, accuracy: 1e-3)
        XCTAssertGreaterThan(simd_dot(refined.normal, SIMD3(0, 0, 1)), 0.95)
    }

    func testRefineMeshHitFallsBackWhenNeighborhoodSparse() {
        let refined = RulerGeometry.refineMeshHit(
            position: SIMD3(0, 1, -2),
            triangleNormal: SIMD3(0, 0, 1),
            nearbyPoints: [SIMD3(0, 1, -2)],
            camera: SIMD3(0, 1, 0)
        )
        XCTAssertFalse(refined.hasPlane)
        XCTAssertEqual(refined.position.z, -2, accuracy: 1e-6)
    }

    func testHitRangeRejectsHorizonGhosts() {
        XCTAssertTrue(RulerGeometry.isHitInRange(distanceFromCamera: 2.5))
        XCTAssertTrue(RulerGeometry.isHitInRange(distanceFromCamera: 8))
        XCTAssertFalse(RulerGeometry.isHitInRange(distanceFromCamera: 0.01))
        XCTAssertFalse(RulerGeometry.isHitInRange(distanceFromCamera: 71.375))
    }

    func testDistanceMmRoundsKnownSpan() {
        let a = SIMD3<Float>(0, 1, 0)
        let b = SIMD3<Float>(2.16, 1, 0)
        XCTAssertEqual(RulerGeometry.distanceMm(from: a, to: b), 2160)
    }
}
