import Foundation

enum JSONExportBuilder {
    static func build(project: Project, roomId: UUID? = nil, wallId: UUID? = nil) -> FitScanExportDocument {
        let rooms: [Room]
        if let roomId {
            rooms = project.rooms.filter { $0.id == roomId }
        } else {
            rooms = project.rooms
        }

        let exportRooms: [ExportRoom] = rooms.map { room in
            let walls = room.walls.filter { wall in
                if let wallId { return wall.id == wallId }
                return true
            }.map(mapWall)
            return ExportRoom(id: room.id.uuidString, name: room.name, walls: walls)
        }

        return FitScanExportDocument(
            schemaVersion: FitScanExportDocument.schemaVersion,
            app: "FitScan",
            exportedAt: DateFormatters.iso8601.string(from: Date()),
            project: ExportProject(
                id: project.id.uuidString,
                name: project.name,
                clientName: project.clientName,
                address: project.address,
                rooms: exportRooms
            )
        )
    }

    static func data(project: Project, roomId: UUID? = nil, wallId: UUID? = nil) throws -> Data {
        let doc = build(project: project, roomId: roomId, wallId: wallId)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(doc)
    }

    private static func mapWall(_ wall: Wall) -> ExportWall {
        ExportWall(
            id: wall.id.uuidString,
            label: wall.label,
            kind: wall.kind.rawValue,
            widthMm: wall.width.valueMm,
            widthUncertaintyMm: wall.width.uncertaintyMm,
            heightMm: wall.height.valueMm,
            heightUncertaintyMm: wall.height.uncertaintyMm,
            depthMm: wall.depth.valueMm,
            depthUncertaintyMm: wall.depth.uncertaintyMm,
            confidence: wall.width.confidence.rawValue,
            profileSamples: wall.profileSamples.map {
                ExportProfileSample(xMm: $0.xMm, deviationMm: $0.deviationMm, heightMm: $0.heightMm)
            },
            skirting: wall.skirting.present
                ? ExportSkirting(
                    present: true,
                    heightMm: wall.skirting.heightMm,
                    thicknessMm: wall.skirting.thicknessMm,
                    clearanceHintMm: wall.skirting.clearanceHintMm
                )
                : ExportSkirting(present: false, heightMm: nil, thicknessMm: nil, clearanceHintMm: nil)
        )
    }
}
