import SwiftUI

struct SkirtingEditorView: View {
    let projectId: UUID
    let wall: Wall

    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var present = false
    @State private var heightText = ""
    @State private var thicknessText = ""

    private var draft: SkirtingInfo? {
        guard present else { return SkirtingInfo.none }
        guard let height = Int(heightText), let thickness = Int(thicknessText),
              height > 0, thickness > 0, height <= Int(Int32.max), thickness <= Int(Int32.max)
        else { return nil }
        if wall.skirting.present, height == wall.skirting.heightMm, thickness == wall.skirting.thicknessMm {
            return wall.skirting
        }
        var info = SkirtingInfo.leftInPlace(heightMm: height, thicknessMm: thickness)
        info.source = .manual
        return info
    }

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
                        MillimeterField(label: "walls.skirting.height", text: $heightText)
                        MillimeterField(label: "walls.skirting.thickness", text: $thicknessText)
                    } footer: {
                        if draft == nil { Text("results.skirting.confirm") }
                    }
                    if let draft {
                        Section { SkirtingSection(info: draft) }
                    }
                }
            }
            .fieldBackground()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(String(localized: "walls.skirting"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.save")) { save() }
                        .disabled(draft == nil || draft == wall.skirting)
                }
            }
            .onAppear {
                present = wall.skirting.present
                heightText = wall.skirting.heightMm.map(String.init) ?? ""
                thicknessText = wall.skirting.thicknessMm.map(String.init) ?? ""
            }
        }
    }

    private func save() {
        guard let draft else { return }
        var updated = wall
        updated.skirting = draft
        store.updateWall(projectId: projectId, wall: updated)
        dismiss()
    }
}

struct SkirtingSection: View {
    let info: SkirtingInfo

    var body: some View {
        VStack(alignment: .leading, spacing: Field.gap) {
            if info.present {
                if let clearance = info.clearanceHintMm {
                    HStack(spacing: 16) {
                        // Cross-section of the wall, retained trim and the clearance beneath the toe.
                        ZStack(alignment: .bottomLeading) {
                            Rectangle().fill(.secondary.opacity(0.35)).frame(width: 12, height: 78)
                            Rectangle().fill(.secondary.opacity(0.35)).frame(width: 84, height: 5)
                            Rectangle().fill(Field.accent).frame(width: 22, height: 36).offset(x: 12, y: -5)
                            Image(systemName: "arrow.left.and.right").font(.footnote)
                                .foregroundStyle(Field.accent).offset(x: 13, y: -46)
                        }
                        .environment(\.layoutDirection, .leftToRight)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("walls.skirting.clearance").font(Field.caption)
                            Text(MeasurementFormatterUtil.shared.formatMm(clearance))
                                .font(.title2.bold().monospacedDigit()).foregroundStyle(Field.accent)
                        }
                    }
                    Text("results.section").font(.caption).foregroundStyle(.secondary)
                }
                if let height = info.heightMm {
                    LabeledContent("walls.skirting.height", value: MeasurementFormatterUtil.shared.formatMm(height))
                }
                if let thickness = info.thicknessMm {
                    LabeledContent("walls.skirting.thickness", value: MeasurementFormatterUtil.shared.formatMm(thickness))
                }
                Text(info.source?.label ?? String(localized: "source.unknown"))
                    .font(Field.caption).foregroundStyle(.secondary)
                FieldNotice(text: String(localized: "results.skirting.hint"))
            } else {
                Text("results.skirting.absent").foregroundStyle(.secondary)
            }
        }
    }
}
