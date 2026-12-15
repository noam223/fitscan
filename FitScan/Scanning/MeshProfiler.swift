import Foundation
import simd

struct ProfileAnalysis: Equatable {
    var samples: [ProfileSample]
    var residualRmsMm: Double
    var coverageRatio: Double
    var pointCount: Int
}

/// Samples wall profile deviation along width at several heights.
struct MeshProfiler {
    func sampleStubProfile(widthMm: Int, heightMm: Double, stepMm: Int = 200) -> [ProfileSample] {
        guard widthMm > 0 else { return [] }
        return stride(from: 0, through: widthMm, by: stepMm).map { x in
            let t = Double(x) / Double(max(widthMm, 1))
            let deviation = 4.0 * sin(t * .pi) - 0.5
            return ProfileSample(xMm: Double(x), deviationMm: deviation, heightMm: heightMm)
        }
    }

    /// Residual-based uncertainty hint from profile samples (mm).
    func uncertaintyFromProfile(_ samples: [ProfileSample]) -> Int {
        guard samples.count >= 2 else { return 8 }
        let deviations = samples.map(\.deviationMm)
        let mean = deviations.reduce(0, +) / Double(deviations.count)
        let variance = deviations.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(deviations.count)
        let rms = sqrt(variance)
        return max(3, min(12, Int(rms.rounded()) + 3))
    }

    /// Profile the wall strip: deviation vs best-fit plane, at 2–3 heights.
    func analyzeWall(
        vertices: [SIMD3<Float>],
        frame: WallFrame,
        planeRmsMeters: Float,
        heightMinMeters: Float,
        heightMaxMeters: Float,
        stepMm: Double = 100
    ) -> ProfileAnalysis? {
        let strip = MeshGeometry.filterWallStrip(
            vertices: vertices,
            frame: frame,
            planeToleranceMeters: 0.12
        )
        guard strip.count >= 40 else { return nil }

        let heightSpan = heightMaxMeters - heightMinMeters
        guard heightSpan > 0.25 else { return nil }

        // Sample at low / mid / high — classic installer pattern.
        let relativeHeights: [Float] = [0.15, 0.50, 0.85]
        let heightMeters = relativeHeights.map { heightMinMeters + heightSpan * $0 }

        let widthMm = Double(frame.widthMeters * MeshGeometry.metersToMm)
        var samples: [ProfileSample] = []
        let bandMeters: Float = 0.06
        let columnMeters: Float = 0.04

        var step = stepMm
        if widthMm / step > 40 {
            step = widthMm / 30
        }

        var x = 0.0
        while x <= widthMm + 0.1 {
            let xMeters = Float(x / 1000)
            for h in heightMeters {
                let column = strip.filter { p in
                    let local = MeshGeometry.toLocal(p, frame: frame)
                    return abs(local.x - xMeters) <= columnMeters
                        && abs(local.y - h) <= bandMeters
                }
                guard column.count >= 3 else { continue }
                let meanDev = column
                    .map { MeshGeometry.toLocal($0, frame: frame).z }
                    .reduce(0, +) / Float(column.count)
                samples.append(
                    ProfileSample(
                        xMm: x,
                        deviationMm: Double(meanDev * MeshGeometry.metersToMm),
                        heightMm: Double((h - heightMinMeters) * MeshGeometry.metersToMm)
                    )
                )
            }
            x += step
        }

        guard samples.count >= 6 else { return nil }

        let residualRmsMm = Double(planeRmsMeters * MeshGeometry.metersToMm)
        let expectedColumns = max(1, Int(widthMm / step) * heightMeters.count)
        let coverageRatio = min(1, Double(samples.count) / Double(expectedColumns))

        return ProfileAnalysis(
            samples: samples.sorted { lhs, rhs in
                if lhs.heightMm == rhs.heightMm { return lhs.xMm < rhs.xMm }
                return lhs.heightMm < rhs.heightMm
            },
            residualRmsMm: residualRmsMm,
            coverageRatio: coverageRatio,
            pointCount: strip.count
        )
    }

    func uncertaintyMm(
        planeRmsMm: Double,
        coverageRatio: Double,
        trackingNormal: Bool,
        triangleCount: Int
    ) -> Int {
        // Residual of the wall face, plus small penalties — do not double-count a crude
        // triangle/8000 proxy as “coverage” (that falsely marked clean scans as ±20 low).
        var u = planeRmsMm + 2.0
        if coverageRatio < 0.35 { u += 2 }
        if coverageRatio < 0.22 { u += 2 }
        if !trackingNormal { u += 2 }
        if triangleCount < 1_500 { u += 2 }
        else if triangleCount < 3_500 { u += 1 }
        // Large residuals must not be hidden by a presentation cap.
        return max(3, Int(u.rounded()))
    }
}
