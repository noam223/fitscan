import SwiftUI

struct DimensionOverrideView: View {
    let projectId: UUID
    let wall: Wall

    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var widthText = ""
    @State private var heightText = ""
    @State private var depthText = ""

    private var valid: Bool {
        isValid(widthText, wall.width) && isValid(heightText, wall.height) && isValid(depthText, wall.depth)
    }

    private func isValid(_ text: String, _ current: DimensionMm) -> Bool {
        if text.isEmpty { return !current.isMeasured }
        guard let value = Int(text) else { return false }
        return (1...Int(Int32.max)).contains(value)
    }

    private var changed: Bool {
        Int(widthText) != wall.width.valueMm || Int(heightText) != wall.height.valueMm ||
            Int(depthText) != wall.depth.valueMm
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    FieldNotice(text: String(localized: "walls.override_warning"), warning: true)
                }
                Section {
                    MillimeterField(label: "walls.width", text: $widthText)
                    MillimeterField(label: "walls.height", text: $heightText)
                    MillimeterField(label: "walls.depth", text: $depthText)
                } footer: {
                    if !valid { FieldNotice(text: String(localized: "results.invalid"), warning: true) }
                }
            }
            .fieldBackground()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(String(localized: "walls.edit_dimensions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.save")) { save() }
                        .disabled(!valid || !changed)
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
