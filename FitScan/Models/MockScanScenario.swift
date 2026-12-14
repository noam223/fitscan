import Foundation

enum MockScanScenario: String, CaseIterable, Identifiable {
    case nicheWithSkirting
    case fullWallStraight
    case bowedWall

    var id: String { rawValue }

    var localizationKey: String {
        "scan.mock.scenario.\(rawValue)"
    }

    func makeResult(duration: Double) -> ScanResult {
        switch self {
        case .nicheWithSkirting:
            return ScanResult.mockDemo().withDuration(duration)
        case .fullWallStraight:
            let widthMm = 3120
            let heightMm = 2550
            let samples: [ProfileSample] = stride(from: 0, through: widthMm, by: 250).map { x in
                ProfileSample(xMm: Double(x), deviationMm: Double.random(in: -1.2...1.2), heightMm: 1400)
            }
            return ScanResult(
                width: DimensionMm(valueMm: widthMm, uncertaintyMm: 3, confidence: .high),
                height: DimensionMm(valueMm: heightMm, uncertaintyMm: 4, confidence: .high),
                depth: .empty,
                profileSamples: samples,
                skirting: .none,
                capture: .current(duration: duration, triangles: 18_200),
                isMock: true
            )
        case .bowedWall:
            let widthMm = 1640
            let heightMm = 2380
            let samples: [ProfileSample] = stride(from: 0, through: widthMm, by: 100).map { x in
                let t = Double(x) / Double(widthMm)
                let deviation = 7.5 * sin(t * .pi) - 1.0
                return ProfileSample(xMm: Double(x), deviationMm: deviation, heightMm: 1100)
            }
            return ScanResult(
                width: DimensionMm(valueMm: widthMm, uncertaintyMm: 6, confidence: .medium),
                height: DimensionMm(valueMm: heightMm, uncertaintyMm: 7, confidence: .medium),
                depth: DimensionMm(valueMm: 580, uncertaintyMm: 8, confidence: .low),
                profileSamples: samples,
                skirting: .leftInPlace(heightMm: 95, thicknessMm: 12),
                capture: .current(duration: duration, triangles: 9_800),
                isMock: true
            )
        }
    }
}

private extension ScanResult {
    func withDuration(_ duration: Double) -> ScanResult {
        var copy = self
        copy.capture = .current(duration: duration, triangles: copy.capture.meshTriangleCount)
        copy.isMock = true
        return copy
    }
}

extension Wall {
    /// Plain-language fit hint from profile bow (mm).
    var profileSummarySentence: String? {
        guard !profileSamples.isEmpty else { return nil }
        let maxAbs = profileSamples.map { abs($0.deviationMm) }.max() ?? 0
        let maxMm = Int(maxAbs.rounded())
        guard maxMm > 0 else {
            return String(localized: "walls.profile.summary.flat")
        }
        return String(format: String(localized: "walls.profile.summary.bow"), locale: .current, maxMm)
    }
}
