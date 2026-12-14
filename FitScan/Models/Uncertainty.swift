import Foundation

enum Confidence: String, Codable, CaseIterable, Identifiable {
    case low
    case medium
    case high

    var id: String { rawValue }

    var localizationKey: String {
        "walls.confidence.\(rawValue)"
    }
}

struct DimensionMm: Codable, Equatable, Hashable {
    var valueMm: Int?
    var uncertaintyMm: Int?
    var confidence: Confidence

    static let empty = DimensionMm(valueMm: nil, uncertaintyMm: nil, confidence: .low)

    var isMeasured: Bool { valueMm != nil }
}

struct ProfileSample: Codable, Equatable, Hashable, Identifiable {
    var id: UUID
    var xMm: Double
    var deviationMm: Double
    var heightMm: Double

    init(id: UUID = UUID(), xMm: Double, deviationMm: Double, heightMm: Double) {
        self.id = id
        self.xMm = xMm
        self.deviationMm = deviationMm
        self.heightMm = heightMm
    }
}

struct SkirtingInfo: Codable, Equatable, Hashable {
    var present: Bool
    var heightMm: Int?
    var thicknessMm: Int?
    /// How much cabinet toe / side must clear when skirting stays in place.
    var clearanceHintMm: Int?

    static let none = SkirtingInfo(present: false, heightMm: nil, thicknessMm: nil, clearanceHintMm: nil)

    static func leftInPlace(heightMm: Int, thicknessMm: Int) -> SkirtingInfo {
        SkirtingInfo(
            present: true,
            heightMm: heightMm,
            thicknessMm: thicknessMm,
            clearanceHintMm: thicknessMm
        )
    }
}

struct CaptureMetadata: Codable, Equatable, Hashable {
    var deviceModel: String
    var iosVersion: String
    var scanDurationSeconds: Double?
    var meshTriangleCount: Int?
    var capturedAt: Date

    static func current(duration: Double? = nil, triangles: Int? = nil) -> CaptureMetadata {
        CaptureMetadata(
            deviceModel: DeviceInfo.modelIdentifier,
            iosVersion: DeviceInfo.systemVersion,
            scanDurationSeconds: duration,
            meshTriangleCount: triangles,
            capturedAt: Date()
        )
    }
}
