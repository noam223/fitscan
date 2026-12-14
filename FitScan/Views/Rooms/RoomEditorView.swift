import SwiftUI

struct RoomEditorView: View {
    enum Mode {
        case create
        case edit(Room)
    }

    let projectId: UUID
    let mode: Mode
    var onCreate: ((UUID) -> Void)? = nil

    @Environment(ProjectStore.self) private var store

    @State private var name = ""
    @State private var notes = ""

    var body: some View {
        let suggestedName = suggestion
        WorkspaceEditor(title: suggestedName == nil ? "rooms.edit" : "rooms.new",
                        nameLabel: "rooms.name", name: $name, suggestion: suggestedName, save: save) {
            Section {
                Menu {
                    ForEach(presets, id: \.self) { preset in
                        Button(preset) { name = preset }
                    }
                } label: {
                    Label("rooms.presets", systemImage: "list.bullet").frame(minHeight: 44)
                }
            }
            Section("projects.optional") {
                TextField("rooms.notes", text: $notes, axis: .vertical).lineLimit(2...5)
            }
        }
        .onAppear {
            if case .edit(let room) = mode {
                name = room.name
                notes = room.notes ?? ""
            }
        }
    }

    private var presets: [String] {
        [String(localized: "rooms.placeholder"), String(localized: "rooms.living"),
         String(localized: "rooms.kitchen"), String(localized: "rooms.hall")]
    }

    private var suggestion: String? {
        guard case .create = mode else { return nil }
        let names = store.project(id: projectId)?.rooms.map(\.name) ?? []
        return WorkspaceNames.next(String(localized: "rooms.room"), among: names)
    }

    private func save(_ name: String) {
        switch mode {
        case .create:
            if let room = store.addRoom(projectId: projectId, name: name, notes: notes) {
                onCreate?(room.id)
            }
        case .edit(var room):
            room.name = name
            let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            room.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
            store.updateRoom(room)
        }
    }
}
