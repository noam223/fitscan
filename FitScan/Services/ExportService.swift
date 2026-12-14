import Foundation

struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
    let label: String
}

enum ExportService {
    static func exportJSON(project: Project, roomId: UUID? = nil, wallId: UUID? = nil) throws -> URL {
        let data = try JSONExportBuilder.data(project: project, roomId: roomId, wallId: wallId)
        let name = safeFilename(project.name) + ".json"
        return try writeTemp(data: data, filename: name)
    }

    static func exportPDF(project: Project, roomId: UUID? = nil, wallId: UUID? = nil) throws -> URL {
        let data = try PDFExportBuilder.build(project: project, roomId: roomId, wallId: wallId)
        let name = safeFilename(project.name) + ".pdf"
        return try writeTemp(data: data, filename: name)
    }

    private static func writeTemp(data: Data, filename: String) throws -> URL {
        // Each share must reference exactly the previewed snapshot, even for identically named projects.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FitScanExport", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func safeFilename(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = String(trimmed.prefix(60)).replacingOccurrences(of: "/", with: "-")
        return cleaned.isEmpty || cleaned.utf8.count > 240 ? "FitScan" : cleaned
    }
}
