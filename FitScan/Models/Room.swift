import Foundation

struct Room: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var projectId: UUID
    var name: String
    var floorLevel: String?
    var notes: String?
    var walls: [Wall]
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        projectId: UUID,
        name: String,
        floorLevel: String? = nil,
        notes: String? = nil,
        walls: [Wall] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.projectId = projectId
        self.name = name
        self.floorLevel = floorLevel
        self.notes = notes
        self.walls = walls
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    mutating func touch() {
        updatedAt = Date()
    }
}
