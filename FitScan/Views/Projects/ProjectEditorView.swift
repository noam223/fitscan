import SwiftUI

struct ProjectEditorView: View {
    enum Mode {
        case create
        case edit(Project)
    }

    let mode: Mode
    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var clientName = ""
    @State private var address = ""
    @State private var notes = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "projects.name"), text: $name)
                    TextField(String(localized: "projects.client"), text: $clientName)
                    TextField(String(localized: "projects.address"), text: $address)
                }
                Section {
                    TextField(String(localized: "projects.notes"), text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "projects.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "projects.save")) { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear(perform: populate)
        }
    }

    private var title: String {
        switch mode {
        case .create: String(localized: "projects.new")
        case .edit: String(localized: "common.edit")
        }
    }

    private func populate() {
        if case .edit(let project) = mode {
            name = project.name
            clientName = project.clientName ?? ""
            address = project.address ?? ""
            notes = project.notes ?? ""
        }
    }

    private func save() {
        switch mode {
        case .create:
            _ = store.createProject(
                name: name,
                clientName: clientName,
                address: address,
                notes: notes
            )
        case .edit(var project):
            project.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            project.clientName = clientName.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            project.address = address.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            project.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            store.updateProject(project)
        }
        dismiss()
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
