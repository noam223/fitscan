import Foundation

enum MeasurementMethod: String, Codable, CaseIterable {
    case lidarRaycast
    case meshSlice
    case manualOverride
}

struct Measurement: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var wallId: UUID
    var name: String
    var valueMm: Int
    var uncertaintyMm: Int
    var method: MeasurementMethod
    var createdAt: Date

    init(
        id: UUID = UUID(),
        wallId: UUID,
        name: String,
        valueMm: Int,
        uncertaintyMm: Int,
        method: MeasurementMethod,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.wallId = wallId
        self.name = name
        self.valueMm = valueMm
        self.uncertaintyMm = uncertaintyMm
        self.method = method
        self.createdAt = createdAt
    }
}
