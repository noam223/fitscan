import XCTest
import simd
@testable import FitScan

final class RulerGeometryTests: XCTestCase {
    func testSnapProjectsOntoFirstPlaneWithinTolerance() {
        let plane = RulerGeometry.Plane(position: SIMD3(0, 0, 0), normal: SIMD3(0, 0, 1))
        // 4 cm off the wall — should snap back to z = 0.
        let snapped = RulerGeometry.snapToPlane(SIMD3(1.2, 1.1, 0.04), plane: plane)
        XCTAssertEqual(snapped.z, 0, accuracy: 1e-5)
        XCTAssertEqual(snapped.x, 1.2, accuracy: 1e-5)
        XCTAssertEqual(snapped.y, 1.1, accuracy: 1e-5)
    }

    func testSnapLeavesDistantHitsAlone() {
        let plane = RulerGeometry.Plane(position: SIMD3(0, 0, 0), normal: SIMD3(0, 0, 1))
        // 25 cm off — beyond MeasureWithAR's 12 cm tolerance.
        let point = SIMD3(1, 1, 0.25)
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

    func testMedianAndStabilityRejectOutliers() {
        let tight: [SIMD3<Float>] = [
            SIMD3(1.00, 1.00, 0),
            SIMD3(1.005, 1.002, 0.001),
            SIMD3(0.997, 0.999, -0.001),
            SIMD3(1.002, 1.001, 0),
        ]
        XCTAssertTrue(RulerGeometry.samplesAreStable(tight))
        let median = try XCTUnwrap(RulerGeometry.medianPosition(tight))
        XCTAssertEqual(median.x, 1.001, accuracy: 0.01)

        let loose = tight + [SIMD3(1.20, 1.00, 0)]
        XCTAssertFalse(RulerGeometry.samplesAreStable(loose))
    }

    func testProjectOntoPlaneRemovesCentimeterBias() {
        let plane = RulerGeometry.Plane(position: SIMD3(0, 1, 0), normal: SIMD3(0, 1, 0))
        // 3 cm above the shelf — the bias we kept seeing vs Apple Measure.
        let a = RulerGeometry.projectOntoPlane(SIMD3(0.2, 1.03, -1.0), plane: plane)
        let b = RulerGeometry.projectOntoPlane(SIMD3(0.8, 0.98, -1.0), plane: plane)
        XCTAssertEqual(a.y, 1, accuracy: 1e-5)
        XCTAssertEqual(b.y, 1, accuracy: 1e-5)
        XCTAssertEqual(simd_distance(a, b), 0.6, accuracy: 1e-4)
    }

    func testOppositeWallsAreNotSameSurface() {
        let wallA = RulerGeometry.Plane(position: .zero, normal: SIMD3(0, 0, 1))
        // Parallel opposite wall faces the other way.
        XCTAssertFalse(RulerGeometry.isSameSurface(hitNormal: SIMD3(0, 0, -1), plane: wallA))
        XCTAssertNil(
            RulerGeometry.snapToPlaneIfSameSurface(
                SIMD3(0, 1, -3),
                hitNormal: SIMD3(0, 0, -1),
                plane: wallA
            )
        )
        // Same wall micro-jitter still snaps.
        let snapped = RulerGeometry.snapToPlaneIfSameSurface(
            SIMD3(0.5, 1.2, 0.02),
            hitNormal: SIMD3(0, 0, 1),
            plane: wallA
        )
        XCTAssertEqual(try XCTUnwrap(snapped).z, 0, accuracy: 1e-5)
    }
}
