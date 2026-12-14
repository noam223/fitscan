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

    @State private var label = ""
    @State private var kind: WallKind = .fullWall

    var body: some View {
        let suggestedName = suggestion
        WorkspaceEditor(title: suggestedName == nil ? "rooms.edit_wall" : "walls.new",
                        nameLabel: "walls.label", name: $label, suggestion: suggestedName, save: save) {
            Picker("walls.kind", selection: $kind) {
                ForEach(WallKind.allCases) { kind in
                    Text(LocalizedStringKey(kind.localizationKey)).tag(kind)
                }
            }
            .pickerStyle(.inline)
        }
        .onAppear {
            switch mode {
            case .edit(let wall):
                label = wall.label
                kind = wall.kind
            case .create:
                if let last = walls.last, !last.isDemo, last.kind != .custom {
                    kind = last.kind
                }
            }
        }
    }

    private var walls: [Wall] {
        store.room(projectId: projectId, roomId: roomId)?.walls ?? []
    }

    private var suggestion: String? {
        guard case .create = mode else { return nil }
        return Self.suggestedLabel(for: kind, walls: walls)
    }

    static func suggestedLabel(for kind: WallKind, walls: [Wall]) -> String {
        let base = kind == .fullWall || kind == .custom
            ? String(localized: "rooms.wall")
            : String(localized: String.LocalizationValue(kind.localizationKey))
        return WorkspaceNames.next(base, among: walls.map(\.label))
    }

    private func save(_ label: String) {
        switch mode {
        case .create:
            store.addWall(
                projectId: projectId,
                roomId: roomId,
                label: label,
                kind: kind
            )
        case .edit(var wall):
            wall.label = label
            wall.kind = kind
            store.updateWall(projectId: projectId, wall: wall)
        }
    }
}
