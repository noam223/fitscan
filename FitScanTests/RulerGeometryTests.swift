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

    func testOnlySameFacingSurfaceCountsAsSame() {
        let wall = RulerGeometry.Plane(position: .zero, normal: SIMD3(0, 0, 1))
        XCTAssertTrue(RulerGeometry.isSameSurface(hitNormal: SIMD3(0.05, 0, 1), plane: wall))
        // Opposite wall faces back toward us; adjoining wall is perpendicular.
        XCTAssertFalse(RulerGeometry.isSameSurface(hitNormal: SIMD3(0, 0, -1), plane: wall))
        XCTAssertFalse(RulerGeometry.isSameSurface(hitNormal: SIMD3(1, 0, 0), plane: wall))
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

    func testFastCameraMoveIsFlagged() {
        XCTAssertTrue(RulerGeometry.cameraMovedTooFast(distanceMeters: 0.05, dtSeconds: 0.033))
        XCTAssertFalse(RulerGeometry.cameraMovedTooFast(distanceMeters: 0.01, dtSeconds: 0.033))
        XCTAssertFalse(RulerGeometry.cameraMovedTooFast(distanceMeters: 2, dtSeconds: 0))
    }

    func testRobustPositionDropsASingleOutlier() {
        let points: [SIMD3<Float>] = [
            SIMD3(1, 0, 0),
            SIMD3(1.002, 0, 0),
            SIMD3(0.998, 0, 0),
            SIMD3(1.001, 0, 0),
            SIMD3(1.4, 0, 0),
        ]
        let locked = try XCTUnwrap(RulerGeometry.robustPosition(points))
        XCTAssertEqual(locked.x, 1.001, accuracy: 0.01)
        XCTAssertEqual(locked.y, 0, accuracy: 0.001)
    }

    func testScaleFitRecoversAKnownLine() {
        let measured: [Float] = [1, 2, 3]
        let reference: [Float] = [1.02, 2.04, 3.06]
        let fit = try XCTUnwrap(RulerCalibrationMath.fitScaleOffset(measured: measured, reference: reference))
        XCTAssertEqual(fit.scale, 1.02, accuracy: 0.001)
        XCTAssertEqual(fit.offset, 0, accuracy: 0.01)
    }
}
