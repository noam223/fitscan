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
    /// Optional so stores written before cabinet planning still decode.
    var cabinet: CabinetFit? = nil

    var capture: CaptureMetadata?
    // Retain the origin of the profile even after editing all linear dimensions.
    var isMock: Bool?
    var thumbnailPath: String?

    var createdAt: Date
    var updatedAt: Date

    var isScanned: Bool {
        width.isMeasured || height.isMeasured || depth.isMeasured
    }

    var hasCompleteDimensions: Bool { width.isMeasured && height.isMeasured }
    var isDemo: Bool { isMock == true }
    var dimensions: [DimensionMm] { [width, height, depth].filter(\.isMeasured) }
    var hasManualEdits: Bool { dimensions.contains { $0.source == .manual } }
    var needsReview: Bool {
        isScanned && (!hasCompleteDimensions || isDemo || dimensions.contains {
            $0.confidence == .low || $0.uncertaintyMm == nil || $0.source == nil
        })
    }

    var overallConfidence: Confidence? {
        let levels = dimensions.map(\.confidence)
        return Confidence.allCases.first { levels.contains($0) }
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
        isMock = result.isMock
        width = result.width
        height = result.height
        depth = result.depth
        profileSamples = result.profileSamples
        skirting = result.skirting
        capture = result.capture
        updatedAt = Date()
    }

    mutating func applyManualOverride(widthMm: Int?, heightMm: Int?, depthMm: Int?) {
        let previous = dimensions
        width.overrideIfChanged(widthMm)
        height.overrideIfChanged(heightMm)
        depth.overrideIfChanged(depthMm)
        guard dimensions != previous else { return }
        updatedAt = Date()
    }
}
