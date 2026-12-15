import Foundation

/// Live scan quality shown while capturing / marking — before the final ± is known.
struct LiveScanQuality: Equatable {
    /// 0…100 estimate of how ready the mesh is for a tight ±.
    var percent: Int
    /// Localization key for the primary tip, if any.
    var tipKey: String?

    /// Dense enough that the old false “low confidence” path from thin mesh is unlikely.
    static let recommendedTriangles = 5_000
    /// Minimum before corner marking is allowed (unchanged product gate).
    static let minimumTriangles = 1_200

    static func live(triangles: Int, trackingNormal: Bool) -> LiveScanQuality {
        if !trackingNormal {
            return LiveScanQuality(percent: max(8, min(35, triangles * 100 / Self.recommendedTriangles)),
                                   tipKey: "scan.quality.tip.tracking")
        }

        let mesh = min(1, Double(triangles) / Double(Self.recommendedTriangles))
        let percent = Int((25 + 75 * mesh).rounded())
        let tipKey: String?
        if triangles < Self.minimumTriangles {
            tipKey = "scan.quality.tip.more_mesh"
        } else if triangles < 3_000 {
            tipKey = "scan.quality.tip.keep_sweeping"
        } else if triangles < Self.recommendedTriangles {
            tipKey = "scan.quality.tip.almost"
        } else {
            tipKey = "scan.quality.tip.ready"
        }
        return LiveScanQuality(percent: min(99, percent), tipKey: tipKey)
    }
}

enum ScanImprovementTip: String, Equatable, CaseIterable {
    case moreMesh = "scan.improve.more_mesh"
    case keepSteady = "scan.improve.keep_steady"
    case coverCorners = "scan.improve.cover_corners"
    case avoidMirrors = "scan.improve.avoid_mirrors"
    case remakeCorners = "scan.improve.remake_corners"
    case cornerSpread = "scan.improve.corner_spread"
    case scanEdges = "scan.improve.scan_edges"

    var localizationKey: String { rawValue }
}
