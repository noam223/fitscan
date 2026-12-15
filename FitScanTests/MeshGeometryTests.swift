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

    func testRayPlaneIntersection() throws {
        let plane = Plane3D(normal: SIMD3(0, 0, 1), point: .zero)
        let ray = CornerRay(origin: SIMD3(1, 1.5, 2), direction: SIMD3(-1, -1.5, -2))
        let hit = try XCTUnwrap(MeshGeometry.intersect(ray, plane: plane))
        XCTAssertEqual(hit.x, 0, accuracy: 0.0001)
        XCTAssertEqual(hit.y, 0, accuracy: 0.0001)
        XCTAssertNil(MeshGeometry.intersect(CornerRay(origin: SIMD3(0, 0, 2), direction: SIMD3(1, 0, 0)),
                                            plane: plane))
    }

    /// A 216 × 235 cm wall with floor, ceiling and side walls around it, marked from the middle
    /// of the room with corner hits that stop 8 cm short along the ray.
    func testWallSizeIsRecoveredFromCornerRays() throws {
        let width: Float = 2.16, height: Float = 2.35
        var vertices: [SIMD3<Float>] = []
        for x in stride(from: Float(0), through: width, by: 0.04) {
            for y in stride(from: Float(0), through: height, by: 0.04) {
                vertices.append(SIMD3(x, y, 0))
            }
        }
        for z in stride(from: Float(0.02), through: 1.5, by: 0.06) {
            for x in stride(from: Float(0), through: width, by: 0.06) {
                vertices.append(SIMD3(x, 0, z))
                vertices.append(SIMD3(x, height, z))
            }
            for y in stride(from: Float(0), through: height, by: 0.06) {
                vertices.append(SIMD3(0, y, z))
                vertices.append(SIMD3(width, y, z))
            }
        }

        let camera = SIMD3<Float>(width / 2, 1.4, 2.2)
        let truth: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(width, 0, 0), SIMD3(width, height, 0), SIMD3(0, height, 0)]
        let rays = truth.map { CornerRay(origin: camera, direction: simd_normalize($0 - camera)) }
        let raw = truth.map { $0 - simd_normalize($0 - camera) * 0.08 }

        let input = WallEstimateInput(
            vertices: vertices,
            corners: WallCornerHits(bottomLeft: raw[0], bottomRight: raw[1], topRight: raw[2], topLeft: raw[3]),
            triangleCount: 6_000,
            coverageScore: 1,
            trackingNormal: true,
            durationSeconds: 20,
            skirting: .none,
            cameraPosition: camera,
            cornerRays: rays
        )
        guard case .success(let result) = DimensionEstimator().estimateWall(input) else {
            return XCTFail("Estimate failed")
        }
        XCTAssertEqual(Double(try XCTUnwrap(result.width.valueMm)), 2160, accuracy: 5)
        XCTAssertEqual(Double(try XCTUnwrap(result.height.valueMm)), 2350, accuracy: 5)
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
