import SwiftUI

struct WallEditorView: View {
    enum Mode {
        case create
        case edit(Wall)
    }

    let projectId: UUID
    let roomId: UUID
    let mode: Mode

    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var label = ""
    @State private var kind: WallKind = .fullWall

    var body: some View {
        NavigationStack {
            Form {
                TextField(String(localized: "walls.label"), text: $label)
                Picker(String(localized: "walls.kind"), selection: $kind) {
                    ForEach(WallKind.allCases) { kind in
                        Text(LocalizedStringKey(kind.localizationKey)).tag(kind)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.save")) { save() }
                        .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if case .edit(let wall) = mode {
                    label = wall.label
                    kind = wall.kind
                }
            }
        }
    }

    private var title: String {
        switch mode {
        case .create: String(localized: "walls.new")
        case .edit: String(localized: "common.edit")
        }
    }

    private func save() {
        switch mode {
        case .create:
            _ = store.addWall(
                projectId: projectId,
                roomId: roomId,
                label: label,
                kind: kind
            )
        case .edit(var wall):
            wall.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
            wall.kind = kind
            store.updateWall(projectId: projectId, wall: wall)
        }
        dismiss()
    }
}
