import SwiftUI

struct RoomEditorView: View {
    enum Mode {
        case create
        case edit(Room)
    }

    let projectId: UUID
    let mode: Mode

    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var notes = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField(String(localized: "rooms.name"), text: $name)
                    .textInputAutocapitalization(.words)
                TextField(String(localized: "rooms.notes"), text: $notes, axis: .vertical)
                    .lineLimit(2...5)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.save")) { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if case .edit(let room) = mode {
                    name = room.name
                    notes = room.notes ?? ""
                }
            }
        }
    }

    private var title: String {
        switch mode {
        case .create: String(localized: "rooms.new")
        case .edit: String(localized: "common.edit")
        }
    }

    private func save() {
        switch mode {
        case .create:
            _ = store.addRoom(projectId: projectId, name: name, notes: notes)
        case .edit(var room):
            room.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            room.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
            store.updateRoom(room)
        }
        dismiss()
    }
}
