import XCTest
import simd
@testable import FitScan

final class MeshGeometryTests: XCTestCase {
    func testDensestDepthBandPrefersNearWallOverMirrorPhantom() {
        var depths: [Float] = []
        for _ in 0..<40 { depths.append(Float.random(in: -0.01...0.01)) }
        for _ in 0..<25 { depths.append(Float.random(in: 1.85...1.95)) }

        let band = MeshGeometry.densestDepthBand(depths, binMeters: 0.025, preferNearZero: true)
        XCTAssertNotNil(band)
        XCTAssertLessThan(abs(band!), 0.05)
    }

    func testReconcileCornersSnapsMirrorOutlier() {
        let bl = SIMD3<Float>(0, 0, 0)
        let br = SIMD3<Float>(2, 0, 0)
        let tr = SIMD3<Float>(2, 2.4, 0)
        // Top-left hit through a mirror: ~9 cm deeper along Z.
        let tl = SIMD3<Float>(0, 2.4, 0.09)

        let result = MeshGeometry.reconcileCorners(
            WallCornerHits(bottomLeft: bl, bottomRight: br, topRight: tr, topLeft: tl),
            outlierMeters: 0.045
        )
        XCTAssertEqual(result.projectedCount, 1)
        XCTAssertEqual(result.corners.topLeft.z, 0, accuracy: 0.001)
        XCTAssertEqual(result.corners.bottomLeft.z, 0, accuracy: 0.001)
    }

    func testFitPlaneRejectsDeepPhantomCluster() {
        var points: [SIMD3<Float>] = []
        for x in stride(from: Float(0), through: 2, by: 0.1) {
            for y in stride(from: Float(0), through: 2.4, by: 0.1) {
                points.append(SIMD3(x, y, 0 + Float.random(in: -0.005...0.005)))
            }
        }
        // Mirror phantoms ~1.9 m behind the wall.
        for x in stride(from: Float(0.4), through: 1.6, by: 0.12) {
            for y in stride(from: Float(0.6), through: 1.8, by: 0.12) {
                points.append(SIMD3(x, y, 1.9))
            }
        }

        let camera = SIMD3<Float>(1, 1.2, 1.5)
        let fitted = MeshGeometry.fitPlaneRejectingDepthOutliers(points: points, camera: camera)
        XCTAssertNotNil(fitted)
        XCTAssertGreaterThan(fitted!.rejectedRatio, 0.05)
        XCTAssertLessThan(abs(fitted!.plane.signedDistance(SIMD3(1, 1, 0))), 0.03)
        XCTAssertGreaterThan(abs(fitted!.plane.signedDistance(SIMD3(1, 1, 1.9))), 1.5)
    }
}
