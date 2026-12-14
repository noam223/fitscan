import Foundation

struct Project: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var name: String
    var clientName: String?
    var address: String?
    var notes: String?
    var rooms: [Room]
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        clientName: String? = nil,
        address: String? = nil,
        notes: String? = nil,
        rooms: [Room] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.clientName = clientName
        self.address = address
        self.notes = notes
        self.rooms = rooms
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    mutating func touch() {
        updatedAt = Date()
    }
}

struct ProjectStoreDocument: Codable, Equatable {
    var schemaVersion: Int
    var projects: [Project]

    static let currentSchemaVersion = 1

    static var empty: ProjectStoreDocument {
        ProjectStoreDocument(schemaVersion: currentSchemaVersion, projects: [])
    }
}
