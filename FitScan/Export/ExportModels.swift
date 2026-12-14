import Foundation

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
}
