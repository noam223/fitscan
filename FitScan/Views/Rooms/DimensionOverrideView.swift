import SwiftUI

struct DimensionOverrideView: View {
    let projectId: UUID
    let wall: Wall

    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var widthText = ""
    @State private var heightText = ""
    @State private var depthText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(String(localized: "walls.override_warning"), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                }
                Section {
                    TextField(String(localized: "walls.width"), text: $widthText)
                        .keyboardType(.numberPad)
                    TextField(String(localized: "walls.height"), text: $heightText)
                        .keyboardType(.numberPad)
                    TextField(String(localized: "walls.depth"), text: $depthText)
                        .keyboardType(.numberPad)
                } footer: {
                    Text("מ״מ")
                }
            }
            .navigationTitle(String(localized: "walls.edit_dimensions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.save")) { save() }
                }
            }
            .onAppear {
                widthText = wall.width.valueMm.map(String.init) ?? ""
                heightText = wall.height.valueMm.map(String.init) ?? ""
                depthText = wall.depth.valueMm.map(String.init) ?? ""
            }
        }
    }

    private func save() {
        var updated = wall
        updated.applyManualOverride(
            widthMm: Int(widthText),
            heightMm: Int(heightText),
            depthMm: Int(depthText)
        )
        store.updateWall(projectId: projectId, wall: updated)
        dismiss()
    }
}
