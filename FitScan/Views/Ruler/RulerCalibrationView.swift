import SwiftUI

/// Log of ruler trials against a tape or Measure, plus the optional scale correction.
struct RulerCalibrationView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = RulerCalibrationStore.shared
    @State private var referenceText = ""
    var pending: RulerTrial?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("ruler.calibration.scale_toggle", isOn: $store.scaleCorrectionEnabled)
                } footer: {
                    Text("ruler.calibration.scale_footer")
                }

                if let summary = store.uncorrectedSummary {
                    Section("ruler.calibration.raw_stats") {
                        stat("ruler.calibration.mean", mm: summary.mean)
                        stat("ruler.calibration.stdev", mm: summary.standardDeviation)
                        LabeledContent("ruler.calibration.count", value: "\(summary.count)")
                    }
                }

                if store.scaleCorrectionEnabled, let fit = store.scaleFit {
                    Section("ruler.calibration.fit") {
                        LabeledContent("ruler.calibration.scale", value: String(format: "%.4f", fit.scale))
                        LabeledContent(
                            "ruler.calibration.offset",
                            value: String(format: "%+.1f mm", fit.offsetMeters * 1000)
                        )
                        stat("ruler.calibration.mean", mm: fit.meanErrorMeters)
                        stat("ruler.calibration.stdev", mm: fit.standardDeviationMeters)
                    }
                }

                if pending != nil {
                    Section("ruler.calibration.save") {
                        TextField("ruler.calibration.reference", text: $referenceText)
                            .keyboardType(.decimalPad)
                        Button("ruler.calibration.save_button") { savePending() }
                            .disabled(referenceMeters == nil)
                    }
                }

                Section("ruler.calibration.trials") {
                    if store.trials.isEmpty {
                        Text("ruler.calibration.empty")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.trials) { trial in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(MeasurementFormatterUtil.shared.formatMm(
                                Int((trial.filteredMeters * 1000).rounded())
                            ))
                            .font(.headline.monospacedDigit())
                            Text(trialDetail(trial))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { store.trials[$0].id }
                        ids.forEach { store.delete(id: $0) }
                    }
                }
            }
            .navigationTitle("ruler.calibration.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("scan.cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu("ruler.calibration.export") {
                        ShareLink(item: store.jsonExport(), preview: SharePreview("ruler-trials.json")) {
                            Text("JSON")
                        }
                        ShareLink(item: store.csvExport(), preview: SharePreview("ruler-trials.csv")) {
                            Text("CSV")
                        }
                    }
                    .disabled(store.trials.isEmpty)
                }
            }
        }
    }

    private var referenceMeters: Float? {
        let cleaned = referenceText.replacingOccurrences(of: ",", with: ".")
        guard let millimeters = Float(cleaned), millimeters > 0 else { return nil }
        return millimeters / 1000
    }

    private func savePending() {
        guard var trial = pending, let referenceMeters else { return }
        trial.referenceMeters = referenceMeters
        store.add(trial)
        referenceText = ""
        dismiss()
    }

    private func stat(_ key: LocalizedStringKey, mm meters: Float) -> some View {
        LabeledContent(key, value: String(format: "%+.1f mm", meters * 1000))
    }

    private func trialDetail(_ trial: RulerTrial) -> String {
        let sources = "\(trial.pointA.hitSource) → \(trial.pointB.hitSource)"
        guard let error = trial.absoluteErrorMeters else {
            return "\(sources) · \(trial.trackingState)"
        }
        return String(format: "%+.1f mm · %@ · %@", error * 1000, sources, trial.trackingState)
    }
}
