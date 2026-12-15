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
    var cameraPosition: SIMD3<Float>?

    var left: SIMD3<Float> { (corners.bottomLeft + corners.topLeft) / 2 }
    var right: SIMD3<Float> { (corners.bottomRight + corners.topRight) / 2 }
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

        let reconciled = MeshGeometry.reconcileCorners(input.corners)
        let c = reconciled.corners
        let bottomSpan = simd_distance(c.bottomLeft, c.bottomRight)
        let topSpan = simd_distance(c.topLeft, c.topRight)
        guard bottomSpan >= 0.05, topSpan >= 0.05 else { return .failure(.edgesTooClose) }

        let mid = (c.bottomLeft + c.bottomRight + c.topLeft + c.topRight) / 4
        let fitRadius = max(0.5, max(bottomSpan, topSpan) * 1.15)
        let fitSeeds = [c.bottomLeft, c.bottomRight, c.topLeft, c.topRight]
        var fitPoints = input.vertices.filter { simd_distance($0, mid) <= fitRadius }
        fitPoints.append(contentsOf: fitSeeds)
        let planeSource = fitPoints.count >= 40 ? fitPoints : input.vertices + fitSeeds
        let fitted: (plane: Plane3D, rmsMeters: Float, rejectedRatio: Float)
        if let robust = MeshGeometry.fitPlaneRejectingDepthOutliers(
            points: planeSource,
            camera: input.cameraPosition
        ) {
            fitted = robust
        } else if let basic = MeshGeometry.fitPlane(points: planeSource) {
            fitted = (basic.plane, basic.rmsMeters, 0)
        } else {
            return .failure(.planeFitFailed)
        }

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

        var widthMeters = (widthBottom + widthTop) / 2
        let heightMeters = (heightLeft + heightRight) / 2
        let heightMin = min(bl.y, br.y, tl.y, tr.y)
        let heightMax = max(bl.y, br.y, tl.y, tr.y)

        // Mirror / wrong-corner hits often stretch width; mesh mid-band is a sanity check.
        var meshWidthDeltaMm = 0.0
        if let meshWidth = MeshGeometry.meshWidthMeters(
            strip: strip,
            frame: frame,
            bandCenterY: (heightMin + heightMax) / 2
        ) {
            let delta = abs(meshWidth - widthMeters)
            meshWidthDeltaMm = Double(delta * MeshGeometry.metersToMm)
            if delta >= 0.04, delta <= 0.25 {
                widthMeters = (widthMeters + meshWidth) / 2
            } else if delta > 0.25, meshWidth >= 0.3 {
                widthMeters = meshWidth
            }
        }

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
        if reconciled.projectedCount > 0 { uncertainty += 2 }
        if fitted.rejectedRatio > 0.25 { uncertainty += 2 }
        if meshWidthDeltaMm > 80 { uncertainty += 2 }
        let conf = confidence(for: uncertainty)
        let heightUncertainty = uncertainty + 1

        var tips: [String] = []
        if input.triangleCount < 3_500 { tips.append(ScanImprovementTip.moreMesh.localizationKey) }
        if analysis.coverageRatio < 0.45 { tips.append(ScanImprovementTip.coverCorners.localizationKey) }
        if !input.trackingNormal { tips.append(ScanImprovementTip.keepSteady.localizationKey) }
        if reconciled.projectedCount > 0 || fitted.rejectedRatio > 0.25 || meshWidthDeltaMm > 80 {
            tips.append(ScanImprovementTip.avoidMirrors.localizationKey)
        }
        if reconciled.projectedCount > 0 { tips.append(ScanImprovementTip.remakeCorners.localizationKey) }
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
