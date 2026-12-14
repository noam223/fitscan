import SwiftUI

struct CabinetEditorView: View {
    let projectId: UUID
    let wall: Wall

    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var planned = false
    @State private var widthText = ""
    @State private var heightText = ""
    @State private var depthText = ""
    @State private var clearance = CabinetFit.defaultClearanceMm

    private let formatter = MeasurementFormatterUtil.shared

    private var draft: CabinetFit?? {
        guard planned else { return .some(nil) }
        guard let width = positive(widthText), let depth = positive(depthText) else { return nil }
        let height: Int?
        if heightText.isEmpty {
            height = nil
        } else if let value = positive(heightText) {
            height = value
        } else {
            return nil
        }
        return .some(CabinetFit(widthMm: width, depthMm: depth, heightMm: height, clearanceMm: clearance))
    }

    private func positive(_ text: String) -> Int? {
        guard let value = Int(text), (1...100_000).contains(value) else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(String(localized: "walls.cabinet.planned"), isOn: $planned)
                } footer: {
                    Text("walls.cabinet.help")
                }
                if planned {
                    Section {
                        MillimeterField(label: "walls.cabinet.width", text: $widthText)
                        MillimeterField(label: "walls.cabinet.height", text: $heightText)
                        MillimeterField(label: "walls.cabinet.depth", text: $depthText)
                    } footer: {
                        Text("walls.cabinet.height.help")
                    }
                    Section {
                        Stepper(value: $clearance, in: 0...30) {
                            LabeledContent("walls.cabinet.clearance", value: formatter.formatMm(clearance))
                                .monospacedDigit()
                        }
                    } footer: {
                        Text("walls.cabinet.clearance.help")
                    }
                    if case .some(.some(let cabinet)) = draft, wall.width.isMeasured {
                        Section {
                            CabinetFitSummary(plan: ClosurePlan(readings: WallBandReadings(wall: wall), cabinet: cabinet))
                        }
                    } else if draft == nil {
                        Section { FieldNotice(text: String(localized: "results.invalid"), warning: true) }
                    }
                }
            }
            .fieldBackground()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(String(localized: "walls.cabinet"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.save")) { save() }
                        .disabled(draft == nil || draft == .some(wall.cabinet))
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        let readings = WallBandReadings(wall: wall)
        let cabinet = wall.cabinet ?? .suggested(forSpanMm: readings.narrowest?.widthMm ?? readings.nominalWidthMm,
                                                 depthMm: wall.depth.valueMm)
        planned = wall.cabinet != nil
        widthText = String(cabinet.widthMm)
        heightText = cabinet.heightMm.map(String.init) ?? ""
        depthText = String(cabinet.depthMm)
        clearance = cabinet.clearanceMm
    }

    private func save() {
        guard let draft else { return }
        var updated = wall
        updated.cabinet = draft
        store.updateWall(projectId: projectId, wall: updated)
        dismiss()
    }
}

/// Closure widths to cut on each side, or how much the cabinet is too wide.
struct CabinetFitSummary: View {
    let plan: ClosurePlan
    private let formatter = MeasurementFormatterUtil.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if plan.fits {
                FieldNotice(text: String(localized: "walls.cabinet.fits"))
            } else {
                FieldNotice(text: String(format: String(localized: "walls.cabinet.too_wide"), locale: .current,
                                         Int64(plan.shortfallMm.rounded(.up))), warning: true)
            }
            side(plan.left, title: "walls.cabinet.closure.left")
            side(plan.right, title: "walls.cabinet.closure.right")
        }
    }

    private func side(_ side: ClosurePlan.Side, title: LocalizedStringKey) -> some View {
        LabeledContent(title) {
            Text(verbatim: range(side))
                .monospacedDigit()
                .foregroundStyle(side.minClosureMm < 0 ? Field.amber : Color.primary)
        }
        .font(.subheadline)
    }

    private func range(_ side: ClosurePlan.Side) -> String {
        let low = Int(side.minClosureMm.rounded(.down)), high = Int(side.maxClosureMm.rounded(.down))
        guard low != high else { return formatter.formatMm(low) }
        return String(format: String(localized: "walls.cabinet.closure.range"), locale: .current,
                      "\u{2066}\(low)–\(high)\u{2069}")
    }
}
