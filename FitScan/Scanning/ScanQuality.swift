import Foundation

/// Live scan quality shown while capturing / marking — before the final ± is known.
struct LiveScanQuality: Equatable {
    /// 0…100 estimate of how ready the mesh is for a tight ±.
    var percent: Int
    /// Primary tip (one sentence).
    var tipKey: String?
    /// Active issues the installer can fix right now (same keys as post-scan tips when possible).
    var causeKeys: [String]

    /// Dense enough that the old false “low confidence” path from thin mesh is unlikely.
    static let recommendedTriangles = 5_000
    /// Minimum before corner marking is allowed (unchanged product gate).
    static let minimumTriangles = 1_200

    struct Input: Equatable {
        var triangles: Int
        var trackingNormal: Bool
        /// Green outline found under the reticle.
        var hasWallOutline: Bool
        /// Nearby mesh looks like mirror / glass phantoms (depth outliers).
        var mirrorRisk: Bool
        /// How many of the four edges met a real surface (nil until an outline exists).
        var boundedEdges: Int?
    }

    static func live(triangles: Int, trackingNormal: Bool) -> LiveScanQuality {
        live(Input(triangles: triangles, trackingNormal: trackingNormal,
                   hasWallOutline: false, mirrorRisk: false, boundedEdges: nil))
    }

    static func live(_ input: Input) -> LiveScanQuality {
        var causes: [String] = []
        var percent: Int
        var tipKey: String?

        if !input.trackingNormal {
            percent = max(8, min(35, input.triangles * 100 / Self.recommendedTriangles))
            tipKey = "scan.quality.tip.tracking"
            causes.append(ScanImprovementTip.keepSteady.localizationKey)
        } else {
            let mesh = min(1, Double(input.triangles) / Double(Self.recommendedTriangles))
            percent = Int((25 + 75 * mesh).rounded())

            if input.triangles < Self.minimumTriangles {
                tipKey = "scan.quality.tip.more_mesh"
                causes.append(ScanImprovementTip.moreMesh.localizationKey)
            } else if input.triangles < 3_000 {
                tipKey = "scan.quality.tip.keep_sweeping"
                causes.append(ScanImprovementTip.moreMesh.localizationKey)
            } else if input.triangles < Self.recommendedTriangles {
                tipKey = "scan.quality.tip.almost"
                causes.append(ScanImprovementTip.coverCorners.localizationKey)
            } else {
                tipKey = "scan.quality.tip.ready"
            }
        }

        if input.mirrorRisk {
            percent = min(percent, 48)
            tipKey = "scan.quality.tip.mirrors"
            causes.append(ScanImprovementTip.avoidMirrors.localizationKey)
        }

        if input.triangles >= Self.minimumTriangles, !input.hasWallOutline {
            percent = min(percent, 55)
            if tipKey != "scan.quality.tip.mirrors", tipKey != "scan.quality.tip.tracking" {
                tipKey = "scan.quality.tip.no_outline"
            }
            causes.append(ScanImprovementTip.scanEdges.localizationKey)
        } else if let bounded = input.boundedEdges, bounded < 4 {
            percent = min(percent, 62)
            if tipKey == "scan.quality.tip.ready" || tipKey == "scan.quality.tip.almost" {
                tipKey = "scan.quality.tip.partial_edges"
            }
            causes.append(ScanImprovementTip.scanEdges.localizationKey)
        }

        // Deduplicate while keeping order.
        var seen = Set<String>()
        causes = causes.filter { seen.insert($0).inserted }

        // Don't claim "ready" while known risks remain.
        if tipKey == "scan.quality.tip.ready", !causes.isEmpty {
            tipKey = causes.contains(ScanImprovementTip.avoidMirrors.localizationKey)
                ? "scan.quality.tip.mirrors"
                : "scan.quality.tip.almost"
        }

        return LiveScanQuality(percent: min(99, max(5, percent)), tipKey: tipKey, causeKeys: causes)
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
