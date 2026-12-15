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
    var corners: WallCornerHits
    var triangleCount: Int
    var coverageScore: Double
    var trackingNormal: Bool
    var durationSeconds: Double
    var skirting: SkirtingInfo
    /// Used to keep the wall face nearest the phone and reject mirror phantoms behind glass.
    var cameraPosition: SIMD3<Float>? = nil
    /// Camera rays at each mark, in BL, BR, TR, TL order.
    var cornerRays: [CornerRay]? = nil

    var left: SIMD3<Float> { (corners.bottomLeft + corners.topLeft) / 2 }
    var right: SIMD3<Float> { (corners.bottomRight + corners.topRight) / 2 }
}

struct CornerRay: Equatable {
    var origin: SIMD3<Float>
    var direction: SIMD3<Float>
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
            height: DimensionMm(valueMm: heightMm, uncertaintyMm: heightUncertainty, confidence: self.confidence(for: heightUncertainty)),
            depth: .empty,
            profileSamples: samples,
            skirting: .none,
            capture: .current(duration: duration, triangles: nil),
            isMock: true
        )
    }

    func estimateWall(_ input: WallEstimateInput) -> Result<ScanResult, MeasurementFailure> {
        guard input.vertices.count >= 80 else { return .failure(.insufficientMesh) }
        guard input.triangleCount >= 400 else { return .failure(.insufficientMesh) }

        let raw = input.corners
        let rawPoints = [raw.bottomLeft, raw.bottomRight, raw.topRight, raw.topLeft]
        guard simd_distance(raw.bottomLeft, raw.bottomRight) >= 0.05,
              simd_distance(raw.topLeft, raw.topRight) >= 0.05
        else { return .failure(.edgesTooClose) }

        // Rough plane through the raw hits, used only to pick out the wall's own mesh.
        guard let seed = MeshGeometry.fitPlane(points: rawPoints, minimumPoints: 4),
              let seedFrame = MeshGeometry.makeWallFrame(
                left: raw.bottomLeft,
                right: raw.bottomRight,
                plane: seed.plane
              )
        else { return .failure(.planeFitFailed) }

        let wallPoints = MeshGeometry.interiorWallPoints(
            vertices: input.vertices,
            corners: rawPoints,
            frame: seedFrame
        )
        guard wallPoints.count >= 40 else { return .failure(.poorCoverage) }
        guard let fitted = MeshGeometry.fitPlaneRejectingDepthOutliers(
            points: wallPoints,
            camera: input.cameraPosition
        ) else { return .failure(.planeFitFailed) }

        // Raycast depth at a corner is unreliable (adjoining surfaces, glass), so take the corner
        // where the aiming ray crosses the wall plane.
        let solved = rawPoints.indices.map { index -> SIMD3<Float> in
            if let rays = input.cornerRays, rays.count == rawPoints.count,
               let hit = MeshGeometry.intersect(rays[index], plane: fitted.plane) {
                return hit
            }
            return fitted.plane.project(rawPoints[index])
        }
        let c = WallCornerHits(bottomLeft: solved[0], bottomRight: solved[1],
                               topRight: solved[2], topLeft: solved[3])
        let cornerShiftMm = zip(rawPoints, solved)
            .map { Double(simd_distance($0, $1) * MeshGeometry.metersToMm) }
            .max() ?? 0

        // Gravity-aligned frame from bottom edge; top corners refine height + taper checks.
        guard let frame = MeshGeometry.makeWallFrame(
            left: c.bottomLeft,
            right: c.bottomRight,
            plane: fitted.plane
        ) else {
            return .failure(.edgesTooClose)
        }

        let strip = MeshGeometry.filterWallStrip(
            vertices: input.vertices,
            frame: frame,
            planeToleranceMeters: 0.05
        )
        let meshExtent = MeshGeometry.heightExtentMeters(strip: strip, frame: frame)

        let bl = MeshGeometry.toLocal(fitted.plane.project(c.bottomLeft), frame: frame)
        let br = MeshGeometry.toLocal(fitted.plane.project(c.bottomRight), frame: frame)
        let tl = MeshGeometry.toLocal(fitted.plane.project(c.topLeft), frame: frame)
        let tr = MeshGeometry.toLocal(fitted.plane.project(c.topRight), frame: frame)

        let widthBottom = abs(br.x - bl.x)
        let widthTop = abs(tr.x - tl.x)
        let heightLeft = abs(tl.y - bl.y)
        let heightRight = abs(tr.y - br.y)
        guard widthBottom >= 0.05, widthTop >= 0.05, heightLeft >= 0.3, heightRight >= 0.3 else {
            return .failure(.edgesTooClose)
        }

        let widthMeters = (widthBottom + widthTop) / 2
        let heightMeters = (heightLeft + heightRight) / 2
        let heightMin = min(bl.y, br.y, tl.y, tr.y)
        let heightMax = max(bl.y, br.y, tl.y, tr.y)

        let stripRmsMeters: Float = {
            guard strip.count >= 20 else { return fitted.rmsMeters }
            var sumSq: Float = 0
            for point in strip {
                let d = fitted.plane.signedDistance(point)
                sumSq += d * d
            }
            return sqrt(sumSq / Float(strip.count))
        }()
        let planeRmsMeters = min(fitted.rmsMeters, stripRmsMeters)

        guard let analysis = profiler.analyzeWall(
            vertices: input.vertices,
            frame: frame,
            planeRmsMeters: planeRmsMeters,
            heightMinMeters: meshExtent?.minY ?? heightMin,
            heightMaxMeters: meshExtent?.maxY ?? heightMax
        ) else {
            return .failure(.poorCoverage)
        }

        // Reject only when the wall strip itself is empty — not the crude triangle/8000 proxy.
        if analysis.coverageRatio < 0.22 {
            return .failure(.poorCoverage)
        }

        let widthMm = Int((widthMeters * MeshGeometry.metersToMm).rounded())
        let heightMm = Int((heightMeters * MeshGeometry.metersToMm).rounded())

        var uncertainty = profiler.uncertaintyMm(
            planeRmsMm: analysis.residualRmsMm,
            coverageRatio: analysis.coverageRatio,
            trackingNormal: input.trackingNormal,
            triangleCount: input.triangleCount
        )
        // Four corners: reward consistency between top/bottom and left/right bands.
        let widthSpreadMm = Double(abs(widthBottom - widthTop) * MeshGeometry.metersToMm)
        let heightSpreadMm = Double(abs(heightLeft - heightRight) * MeshGeometry.metersToMm)
        if widthSpreadMm < 8 && heightSpreadMm < 12 {
            uncertainty = max(3, uncertainty - 1)
        } else if widthSpreadMm > 25 || heightSpreadMm > 30 {
            uncertainty += 2
        }
        if fitted.rejectedRatio > 0.25 { uncertainty += 2 }
        if input.cornerRays == nil { uncertainty += 2 }
        let conf = confidence(for: uncertainty)
        let heightUncertainty = uncertainty + 1

        var tips: [String] = []
        if input.triangleCount < 3_500 { tips.append(ScanImprovementTip.moreMesh.localizationKey) }
        if analysis.coverageRatio < 0.45 { tips.append(ScanImprovementTip.coverCorners.localizationKey) }
        if !input.trackingNormal { tips.append(ScanImprovementTip.keepSteady.localizationKey) }
        if fitted.rejectedRatio > 0.25 { tips.append(ScanImprovementTip.avoidMirrors.localizationKey) }
        if cornerShiftMm > 100 { tips.append(ScanImprovementTip.remakeCorners.localizationKey) }
        if widthSpreadMm > 25 || heightSpreadMm > 30 {
            tips.append(ScanImprovementTip.cornerSpread.localizationKey)
        }
        if conf == .low, tips.isEmpty {
            tips.append(ScanImprovementTip.moreMesh.localizationKey)
            tips.append(ScanImprovementTip.coverCorners.localizationKey)
        }

        let result = ScanResult(
            width: DimensionMm(valueMm: widthMm, uncertaintyMm: uncertainty, confidence: conf),
            height: DimensionMm(
                valueMm: heightMm,
                uncertaintyMm: heightUncertainty,
                confidence: confidence(for: heightUncertainty)
            ),
            depth: .empty,
            profileSamples: analysis.samples,
            skirting: input.skirting,
            capture: .current(duration: input.durationSeconds, triangles: input.triangleCount),
            isMock: false,
            improvementTips: tips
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
