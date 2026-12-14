import SwiftUI

struct ProjectEditorView: View {
    enum Mode {
        case create
        case edit(Project)
    }

    let mode: Mode
    var onCreate: ((UUID) -> Void)? = nil
    @Environment(ProjectStore.self) private var store

    @State private var name = ""
    @State private var clientName = ""
    @State private var address = ""
    @State private var notes = ""

    var body: some View {
        let suggestedName = suggestion
        WorkspaceEditor(title: suggestedName == nil ? "projects.edit" : "projects.new",
                        nameLabel: "projects.name", name: $name, suggestion: suggestedName, save: save) {
            Section("projects.optional") {
                TextField("projects.client", text: $clientName)
                    .textInputAutocapitalization(.words)
                TextField("projects.address", text: $address, axis: .vertical)
                    .lineLimit(1...3)
                TextField("projects.notes", text: $notes, axis: .vertical)
                    .lineLimit(2...6)
            }
        }
        .onAppear(perform: populate)
    }

    private var suggestion: String? {
        guard case .create = mode else { return nil }
        return WorkspaceNames.next(String(localized: "projects.project"), among: store.projects.map(\.name))
    }

    private func populate() {
        if case .edit(let project) = mode {
            name = project.name
            clientName = project.clientName ?? ""
            address = project.address ?? ""
            notes = project.notes ?? ""
        }
    }

    private func save(_ name: String) {
        switch mode {
        case .create:
            let project = store.createProject(
                name: name,
                clientName: clientName,
                address: address,
                notes: notes
            )
            onCreate?(project.id)
        case .edit(var project):
            project.name = name
            project.clientName = clientName.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            project.address = address.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            project.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            store.updateProject(project)
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
