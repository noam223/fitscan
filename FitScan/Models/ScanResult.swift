import Foundation

/// Output of a scan session (real ARKit or simulator mock).
struct ScanResult: Equatable {
    var width: DimensionMm
    var height: DimensionMm
    var depth: DimensionMm
    var profileSamples: [ProfileSample]
    var skirting: SkirtingInfo
    var capture: CaptureMetadata
    var isMock: Bool
    /// Localization keys explaining how to tighten ± on a retake.
    var improvementTips: [String]

    init(width: DimensionMm, height: DimensionMm, depth: DimensionMm,
         profileSamples: [ProfileSample], skirting: SkirtingInfo,
         capture: CaptureMetadata, isMock: Bool,
         improvementTips: [String] = []) {
        let source: DimensionSource = isMock ? .demo : .lidar
        self.width = width.attributed(to: source)
        self.height = height.attributed(to: source)
        self.depth = depth.attributed(to: source)
        self.profileSamples = profileSamples
        self.skirting = skirting
        if skirting.present { self.skirting.source = source }
        self.capture = capture
        self.isMock = isMock
        self.improvementTips = improvementTips
    }

    static func mockDemo() -> ScanResult {
        let widthMm = 1802
        let heightMm = 2405
        // Skirting + 100, mid-height and just under the ceiling; the left edge leans out towards the top.
        let samples = ProfileSample.demoBand(widthMm: widthMm, heightMm: 180, left: 0.5, right: -0.5, bow: 2.5)
            + ProfileSample.demoBand(widthMm: widthMm, heightMm: 1200, left: -1.0, right: 2.0, bow: 3.0)
            + ProfileSample.demoBand(widthMm: widthMm, heightMm: 2300, left: -3.5, right: 1.5, bow: 1.5)
        return ScanResult(
            width: DimensionMm(valueMm: widthMm, uncertaintyMm: 4, confidence: .medium),
            height: DimensionMm(valueMm: heightMm, uncertaintyMm: 5, confidence: .medium),
            depth: DimensionMm(valueMm: 620, uncertaintyMm: 6, confidence: .low),
            profileSamples: samples,
            skirting: .leftInPlace(heightMm: 80, thicknessMm: 14),
            capture: .current(duration: 18, triangles: 12_400),
            isMock: true
        )
    }
}

extension ProfileSample {
    /// Demo samples at one height: the ends sit at the given edge offsets with a sine bow between them.
    static func demoBand(widthMm: Int, heightMm: Double, left: Double, right: Double, bow: Double,
                         stepMm: Int = 200) -> [ProfileSample] {
        var xs = Array(stride(from: 0, to: widthMm, by: stepMm))
        xs.append(widthMm)
        return xs.map { x in
            let t = Double(x) / Double(max(widthMm, 1))
            let deviation = left + (right - left) * t + bow * sin(t * .pi)
            return ProfileSample(xMm: Double(x), deviationMm: deviation, heightMm: heightMm)
        }
    }
}
