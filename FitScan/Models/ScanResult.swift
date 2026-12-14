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

    init(width: DimensionMm, height: DimensionMm, depth: DimensionMm,
         profileSamples: [ProfileSample], skirting: SkirtingInfo,
         capture: CaptureMetadata, isMock: Bool) {
        let source: DimensionSource = isMock ? .demo : .lidar
        self.width = width.attributed(to: source)
        self.height = height.attributed(to: source)
        self.depth = depth.attributed(to: source)
        self.profileSamples = profileSamples
        self.skirting = skirting
        if skirting.present { self.skirting.source = source }
        self.capture = capture
        self.isMock = isMock
    }

    static func mockDemo() -> ScanResult {
        let widthMm = 1802
        let heightMm = 2405
        let samples: [ProfileSample] = stride(from: 0, through: widthMm, by: 200).map { x in
            let mid = Double(widthMm) / 2
            let deviation = 3.0 * sin(Double(x) / mid * .pi) - 1.5
            return ProfileSample(xMm: Double(x), deviationMm: deviation, heightMm: 1200)
        }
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
