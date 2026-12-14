import Foundation
import Observation

@Observable
@MainActor
final class ProjectStore {
    private(set) var projects: [Project] = []
    private(set) var isLoaded = false
    private(set) var loadFailed = false
    private(set) var lastError: String?

    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(fileURL: URL? = nil) {
        let base = fileURL ?? ProjectStore.makeDefaultStoreURL()
        self.fileURL = base
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    /// Nonisolated so default path resolution is safe from any init context.
    nonisolated private static func makeDefaultStoreURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("FitScan", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("projects.json")
    }

    func load() {
        lastError = nil
        loadFailed = false
        defer { isLoaded = true }
        do {
            let data = try Data(contentsOf: fileURL)
            let doc = try decoder.decode(ProjectStoreDocument.self, from: data)
            guard doc.schemaVersion == ProjectStoreDocument.currentSchemaVersion else {
                throw CocoaError(.fileReadUnknown)
            }
            projects = doc.projects.sorted { $0.updatedAt > $1.updatedAt }
        } catch CocoaError.fileReadNoSuchFile {
            projects = []
        } catch {
            loadFailed = true
            lastError = error.localizedDescription
        }
    }

    @discardableResult
    func persist() -> Bool {
        // Never replace an unreadable or newer document with an empty workspace.
        guard !loadFailed else { return false }
        do {
            let doc = ProjectStoreDocument(
                schemaVersion: ProjectStoreDocument.currentSchemaVersion,
                projects: projects
            )
            let data = try encoder.encode(doc)
            try data.write(to: fileURL, options: [.atomic])
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    // MARK: - Projects

    @discardableResult
    func createProject(
        name: String,
        clientName: String? = nil,
        address: String? = nil,
        notes: String? = nil
    ) -> Project {
        var project = Project(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            clientName: Self.nilIfEmpty(clientName),
            address: Self.nilIfEmpty(address),
            notes: Self.nilIfEmpty(notes)
        )
        project.touch()
        projects.insert(project, at: 0)
        persist()
        return project
    }

    func updateProject(_ project: Project) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        var updated = project
        updated.touch()
        projects[index] = updated
        projects.sort { $0.updatedAt > $1.updatedAt }
        persist()
    }

    func deleteProject(id: UUID) {
        projects.removeAll { $0.id == id }
        persist()
    }

    func project(id: UUID) -> Project? {
        projects.first { $0.id == id }
    }

    // MARK: - Rooms

    @discardableResult
    func addRoom(projectId: UUID, name: String, notes: String? = nil) -> Room? {
        guard let pIndex = projects.firstIndex(where: { $0.id == projectId }) else { return nil }
        var room = Room(
            projectId: projectId,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: Self.nilIfEmpty(notes)
        )
        projects[pIndex].rooms.append(room)
        projects[pIndex].touch()
        persist()
        return room
    }

    func updateRoom(_ room: Room) {
        guard let pIndex = projects.firstIndex(where: { $0.id == room.projectId }),
              let rIndex = projects[pIndex].rooms.firstIndex(where: { $0.id == room.id })
        else { return }
        var updated = room
        updated.touch()
        projects[pIndex].rooms[rIndex] = updated
        projects[pIndex].touch()
        persist()
    }

    func deleteRoom(projectId: UUID, roomId: UUID) {
        guard let pIndex = projects.firstIndex(where: { $0.id == projectId }) else { return }
        projects[pIndex].rooms.removeAll { $0.id == roomId }
        projects[pIndex].touch()
        persist()
    }

    func room(projectId: UUID, roomId: UUID) -> Room? {
        projects.first { $0.id == projectId }?.rooms.first { $0.id == roomId }
    }

    // MARK: - Walls

    @discardableResult
    func addWall(projectId: UUID, roomId: UUID, label: String, kind: WallKind = .fullWall) -> Wall? {
        guard let pIndex = projects.firstIndex(where: { $0.id == projectId }),
              let rIndex = projects[pIndex].rooms.firstIndex(where: { $0.id == roomId })
        else { return nil }
        let wall = Wall(
            roomId: roomId,
            label: label.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind
        )
        projects[pIndex].rooms[rIndex].walls.append(wall)
        projects[pIndex].rooms[rIndex].touch()
        projects[pIndex].touch()
        persist()
        return wall
    }

    func updateWall(projectId: UUID, wall: Wall) {
        guard let pIndex = projects.firstIndex(where: { $0.id == projectId }),
              let rIndex = projects[pIndex].rooms.firstIndex(where: { $0.id == wall.roomId }),
              let wIndex = projects[pIndex].rooms[rIndex].walls.firstIndex(where: { $0.id == wall.id })
        else { return }
        var updated = wall
        updated.updatedAt = Date()
        projects[pIndex].rooms[rIndex].walls[wIndex] = updated
        projects[pIndex].rooms[rIndex].touch()
        projects[pIndex].touch()
        persist()
    }

    func deleteWall(projectId: UUID, roomId: UUID, wallId: UUID) {
        guard let pIndex = projects.firstIndex(where: { $0.id == projectId }),
              let rIndex = projects[pIndex].rooms.firstIndex(where: { $0.id == roomId })
        else { return }
        projects[pIndex].rooms[rIndex].walls.removeAll { $0.id == wallId }
        projects[pIndex].rooms[rIndex].touch()
        projects[pIndex].touch()
        persist()
    }

    func wall(projectId: UUID, roomId: UUID, wallId: UUID) -> Wall? {
        room(projectId: projectId, roomId: roomId)?.walls.first { $0.id == wallId }
    }

    func applyScan(projectId: UUID, roomId: UUID, wallId: UUID, result: ScanResult) {
        guard var wall = wall(projectId: projectId, roomId: roomId, wallId: wallId) else { return }
        wall.applyScanResult(result)
        updateWall(projectId: projectId, wall: wall)
    }

    /// Demo hierarchy for Simulator / offline UX testing.
    @discardableResult
    func seedDemoProject() -> Project {
        var project = Project(
            name: String(localized: "demo.name"),
            clientName: String(localized: "demo.client"),
            notes: String(localized: "demo.note")
        )
        var room = Room(projectId: project.id, name: String(localized: "rooms.placeholder"))
        var wall = Wall(roomId: room.id, label: String(localized: "demo.wall"), kind: .niche)
        wall.applyScanResult(MockScanScenario.nicheWithSkirting.makeResult(duration: 16))
        if let span = WallBandReadings(wall: wall).narrowest?.widthMm {
            wall.cabinet = .suggested(forSpanMm: span, depthMm: wall.depth.valueMm)
        }
        room.walls = [wall]
        project.rooms = [room]
        projects.insert(project, at: 0)
        persist()
        return project
    }

    private static func nilIfEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
