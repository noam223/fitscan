import Foundation
import simd

enum MeasurementFailure: Error, Equatable {
    case insufficientMesh
    case edgesTooClose
    case planeFitFailed
    case poorCoverage
    case missingEdges

    var localizationKey: String {
        switch self {
        case .insufficientMesh: "scan.error.insufficient_mesh"
        case .edgesTooClose: "scan.error.edges_too_close"
        case .planeFitFailed: "scan.error.plane_fit"
        case .poorCoverage: "scan.error.poor_coverage"
        case .missingEdges: "scan.error.missing_edges"
        }
    }
}

struct WallEstimateInput {
    var vertices: [SIMD3<Float>]
    var left: SIMD3<Float>
    var right: SIMD3<Float>
    var triangleCount: Int
    var coverageScore: Double
    var trackingNormal: Bool
    var durationSeconds: Double
    var skirting: SkirtingInfo
}

/// Turns mesh / raycast observations into DimensionMm with honest ±.
struct DimensionEstimator {
    private let profiler = MeshProfiler()

    func mockResult(duration: Double) -> ScanResult {
        var result = ScanResult.mockDemo()
        result.capture = .current(duration: duration, triangles: 12_400)
        result.isMock = true
        return result
    }

    func estimateFromStub(
        widthMm: Int,
        heightMm: Int,
        samples: [ProfileSample],
        duration: Double
    ) -> ScanResult {
        let widthUncertainty = profiler.uncertaintyFromProfile(samples)
        let heightUncertainty = max(3, widthUncertainty + 1)
        let confidence = confidence(for: widthUncertainty)

        return ScanResult(
            width: DimensionMm(valueMm: widthMm, uncertaintyMm: widthUncertainty, confidence: confidence),
            height: DimensionMm(valueMm: heightMm, uncertaintyMm: heightUncertainty, confidence: confidence),
            depth: .empty,
            profileSamples: samples,
            skirting: .none,
            capture: .current(duration: duration, triangles: nil),
            isMock: false
        )
    }

    func estimateWall(_ input: WallEstimateInput) -> Result<ScanResult, MeasurementFailure> {
        guard input.vertices.count >= 80 else { return .failure(.insufficientMesh) }
        guard input.triangleCount >= 400 else { return .failure(.insufficientMesh) }

        let span = simd_distance(input.left, input.right)
        guard span >= 0.05 else { return .failure(.edgesTooClose) }

        let mid = (input.left + input.right) / 2
        let fitRadius = max(0.5, span * 1.15)
        let fitPoints = input.vertices.filter { simd_distance($0, mid) <= fitRadius }
        guard let fitted = MeshGeometry.fitPlane(points: fitPoints.count >= 40 ? fitPoints : input.vertices) else {
            return .failure(.planeFitFailed)
        }

        guard let frame = MeshGeometry.makeWallFrame(
            left: input.left,
            right: input.right,
            plane: fitted.plane
        ) else {
            return .failure(.edgesTooClose)
        }

        let strip = MeshGeometry.filterWallStrip(vertices: input.vertices, frame: frame)
        guard let extent = MeshGeometry.heightExtentMeters(strip: strip, frame: frame) else {
            return .failure(.insufficientMesh)
        }

        guard let analysis = profiler.analyzeWall(
            vertices: input.vertices,
            frame: frame,
            planeRmsMeters: fitted.rmsMeters,
            heightMinMeters: extent.minY,
            heightMaxMeters: extent.maxY
        ) else {
            return .failure(.poorCoverage)
        }

        if analysis.coverageRatio < 0.25 || input.coverageScore < 0.12 {
            return .failure(.poorCoverage)
        }

        let widthMm = Int((frame.widthMeters * MeshGeometry.metersToMm).rounded())
        let heightMm = Int(((extent.maxY - extent.minY) * MeshGeometry.metersToMm).rounded())

        let uncertainty = profiler.uncertaintyMm(
            planeRmsMm: analysis.residualRmsMm,
            coverageRatio: min(analysis.coverageRatio, max(input.coverageScore, 0.01)),
            trackingNormal: input.trackingNormal,
            triangleCount: input.triangleCount
        )
        let conf = confidence(for: uncertainty)

        let midHeight = analysis.samples.map(\.heightMm).sorted()
        let targetH = midHeight[midHeight.count / 2]
        let chartSamples = analysis.samples
            .filter { abs($0.heightMm - targetH) < 80 }
            .sorted { $0.xMm < $1.xMm }
        let profileForUI = chartSamples.isEmpty ? analysis.samples : chartSamples

        let result = ScanResult(
            width: DimensionMm(valueMm: widthMm, uncertaintyMm: uncertainty, confidence: conf),
            height: DimensionMm(
                valueMm: heightMm,
                uncertaintyMm: min(15, uncertainty + 1),
                confidence: conf
            ),
            depth: .empty,
            profileSamples: profileForUI,
            skirting: input.skirting,
            capture: .current(duration: input.durationSeconds, triangles: input.triangleCount),
            isMock: false
        )
        return .success(result)
    }

    private func confidence(for uncertaintyMm: Int) -> Confidence {
        switch uncertaintyMm {
        case ...4: return .high
        case 5...7: return .medium
        default: return .low
        }
    }
}
