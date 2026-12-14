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
            // Same relative heights as the mesh profiler: 15 %, 50 % and 85 % of the wall.
            let samples = ProfileSample.demoBand(widthMm: widthMm, heightMm: 383, left: 0, right: 0.5, bow: 1.0, stepMm: 250)
                + ProfileSample.demoBand(widthMm: widthMm, heightMm: 1275, left: 0.3, right: 0.8, bow: 1.2, stepMm: 250)
                + ProfileSample.demoBand(widthMm: widthMm, heightMm: 2168, left: 0.6, right: 1.0, bow: 0.8, stepMm: 250)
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
            // Both edges bow outwards at mid-height, so the middle span is the widest.
            let samples = ProfileSample.demoBand(widthMm: widthMm, heightMm: 195, left: 1.0, right: -1.0, bow: 7.5, stepMm: 100)
                + ProfileSample.demoBand(widthMm: widthMm, heightMm: 1190, left: -2.5, right: 3.5, bow: 6.0, stepMm: 100)
                + ProfileSample.demoBand(widthMm: widthMm, heightMm: 2280, left: -1.0, right: 0.5, bow: 4.0, stepMm: 100)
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
