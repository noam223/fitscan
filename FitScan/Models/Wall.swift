import Foundation

enum WallKind: String, Codable, CaseIterable, Identifiable {
    case fullWall
    case niche
    case opening
    case custom

    var id: String { rawValue }

    var localizationKey: String {
        "walls.kind.\(rawValue)"
    }
}

struct Wall: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var roomId: UUID
    var label: String
    var kind: WallKind

    var width: DimensionMm
    var height: DimensionMm
    var depth: DimensionMm

    var profileSamples: [ProfileSample]
    var skirting: SkirtingInfo
    var measurements: [Measurement]

    var capture: CaptureMetadata?
    var thumbnailPath: String?

    var createdAt: Date
    var updatedAt: Date

    var isScanned: Bool {
        width.isMeasured || height.isMeasured
    }

    init(
        id: UUID = UUID(),
        roomId: UUID,
        label: String,
        kind: WallKind = .fullWall,
        width: DimensionMm = .empty,
        height: DimensionMm = .empty,
        depth: DimensionMm = .empty,
        profileSamples: [ProfileSample] = [],
        skirting: SkirtingInfo = .none,
        measurements: [Measurement] = [],
        capture: CaptureMetadata? = nil,
        thumbnailPath: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.roomId = roomId
        self.label = label
        self.kind = kind
        self.width = width
        self.height = height
        self.depth = depth
        self.profileSamples = profileSamples
        self.skirting = skirting
        self.measurements = measurements
        self.capture = capture
        self.thumbnailPath = thumbnailPath
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    mutating func applyScanResult(_ result: ScanResult) {
        width = result.width
        height = result.height
        depth = result.depth
        profileSamples = result.profileSamples
        skirting = result.skirting
        capture = result.capture
        updatedAt = Date()
    }

    mutating func applyManualOverride(widthMm: Int?, heightMm: Int?, depthMm: Int?) {
        if let widthMm {
            width = DimensionMm(valueMm: widthMm, uncertaintyMm: width.uncertaintyMm, confidence: .low)
        }
        if let heightMm {
            height = DimensionMm(valueMm: heightMm, uncertaintyMm: height.uncertaintyMm, confidence: .low)
        }
        if let depthMm {
            depth = DimensionMm(valueMm: depthMm, uncertaintyMm: depth.uncertaintyMm, confidence: .low)
        }
        updatedAt = Date()
    }
}
