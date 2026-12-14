import SwiftUI

struct SkirtingEditorView: View {
    let projectId: UUID
    let wall: Wall

    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var present = false
    @State private var heightText = ""
    @State private var thicknessText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(String(localized: "walls.skirting.present"), isOn: $present)
                } footer: {
                    Text("walls.skirting.help")
                }

                if present {
                    Section {
                        TextField(String(localized: "walls.skirting.height"), text: $heightText)
                            .keyboardType(.numberPad)
                        TextField(String(localized: "walls.skirting.thickness"), text: $thicknessText)
                            .keyboardType(.numberPad)
                    } footer: {
                        Text("מ״מ — הפינוי מחושב לפי העובי")
                    }
                }
            }
            .navigationTitle(String(localized: "walls.skirting"))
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
                present = wall.skirting.present
                heightText = wall.skirting.heightMm.map(String.init) ?? "80"
                thicknessText = wall.skirting.thicknessMm.map(String.init) ?? "14"
            }
        }
    }

    private func save() {
        var updated = wall
        if present {
            let height = Int(heightText) ?? 80
            let thickness = Int(thicknessText) ?? 14
            updated.skirting = .leftInPlace(heightMm: height, thicknessMm: thickness)
        } else {
            updated.skirting = .none
        }
        updated.updatedAt = Date()
        store.updateWall(projectId: projectId, wall: updated)
        dismiss()
    }
}
