import Foundation

/// The preview and builders share the same selection. JSON preserves planned walls;
/// the printed report only includes walls with readings.
struct ExportScope {
    let rooms: [Room]

    init(project: Project, roomId: UUID?, wallId: UUID?, measuredOnly: Bool) {
        rooms = project.rooms.compactMap { room in
            guard roomId == nil || room.id == roomId else { return nil }
            var selected = room
            selected.walls = room.walls.filter { wall in
                (wallId == nil || wall.id == wallId) && (!measuredOnly || wall.isScanned)
            }
            if selected.walls.isEmpty && (measuredOnly || wallId != nil) { return nil }
            return selected
        }
    }
}

/// Versioned JSON export schema (schemaVersion 1) — machine ingest for AnyCloset / others.
struct FitScanExportDocument: Codable {
    var schemaVersion: Int
    var app: String
    var exportedAt: String
    var project: ExportProject

    static let schemaVersion = 1
}

struct ExportProject: Codable {
    var id: String
    var name: String
    var clientName: String?
    var address: String?
    var rooms: [ExportRoom]
}

struct ExportRoom: Codable {
    var id: String
    var name: String
    var walls: [ExportWall]
}

struct ExportWall: Codable {
    var id: String
    var label: String
    var kind: String
    var widthMm: Int?
    var widthUncertaintyMm: Int?
    var heightMm: Int?
    var heightUncertaintyMm: Int?
    var depthMm: Int?
    var depthUncertaintyMm: Int?
    var confidence: String?
    var widthConfidence: String?
    var heightConfidence: String?
    var depthConfidence: String?
    var widthSource: String?
    var heightSource: String?
    var depthSource: String?
    var isMock: Bool?
    var profileSamples: [ExportProfileSample]
    var skirting: ExportSkirting?
}

struct ExportProfileSample: Codable {
    var xMm: Double
    var deviationMm: Double
    var heightMm: Double
}

struct ExportSkirting: Codable {
    var present: Bool
    var heightMm: Int?
    var thicknessMm: Int?
    var clearanceHintMm: Int?
    var source: String?
}
