import SwiftUI

struct ProfileChartView: View {
    let wall: Wall
    @State private var selected: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let formatter = MeasurementFormatterUtil.shared

    var body: some View {
        let plot = ProfilePlot(wall.profileSamples)
        let active = plot.bands.first { $0.height == selected } ??
            plot.bands.first { $0.samples.contains { abs($0.deviationMm) == plot.peak } }
        VStack(alignment: .leading, spacing: Field.gap) {
            Text("walls.profile").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if let summary = wall.profileSummarySentence {
                Text(summary).font(.body)
            }
            if let active {
                if plot.bands.count > 1 {
                    Picker("results.band", selection: Binding(get: { active.height }, set: { selected = $0 })) {
                        ForEach(plot.bands) { band in
                            Text(formatter.formatMm(Int(band.height.rounded()))).tag(band.height)
                        }
                    }.pickerStyle(.menu)
                }
                let peak = active.samples.map { abs($0.deviationMm) }.max() ?? 0
                LabeledContent("results.band", value: formatter.formatMm(Int(active.height.rounded())))
                chart(plot, active: active, peak: peak)
                    .id(active.height)
                    .transition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selected)
                LabeledContent("walls.profile.max_deviation", value: formatter.formatMm(Int(peak.rounded())))
                    .font(.headline.monospacedDigit())
            }
            Text("walls.profile.help").font(.footnote).foregroundStyle(.secondary)
            if wall.hasManualEdits { FieldNotice(text: String(localized: "results.profile.note")) }
        }.fieldPanel()
    }

    private func chart(_ plot: ProfilePlot, active: ProfilePlot.Band, peak: Double) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .trailing) {
                Text(verbatim: "+\(plot.limit)")
                Spacer()
                Text(verbatim: "0")
                Spacer()
                Text(verbatim: "−\(plot.limit)")
            }.padding(.bottom, 24)
            VStack(spacing: 6) {
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size).insetBy(dx: 5, dy: 6)
                    var grid = Path()
                    for row in 0...4 {
                        let y = rect.minY + rect.height * CGFloat(row) / 4
                        grid.move(to: CGPoint(x: rect.minX, y: y))
                        grid.addLine(to: CGPoint(x: rect.maxX, y: y))
                    }
                    context.stroke(grid, with: .color(.secondary.opacity(0.2)), lineWidth: 1)
                    var zero = Path()
                    zero.move(to: CGPoint(x: rect.minX, y: rect.midY))
                    zero.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                    context.stroke(zero, with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    var curve = Path()
                    for (i, sample) in active.samples.enumerated() {
                        let p = plot.point(sample, in: rect)
                        if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                        let radius: CGFloat = abs(sample.deviationMm) == peak ? 4.5 : 2.5
                        let dot = CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)
                        context.fill(Path(ellipseIn: dot), with: .color(Field.accent))
                    }
                    context.stroke(curve, with: .color(Field.accent), lineWidth: 2)
                }
                HStack {
                    Text(verbatim: "0")
                    Spacer()
                    Text(formatter.formatMm(Int(plot.span.rounded())))
                }
            }
        }
        .font(.caption.monospacedDigit())
        .frame(height: 168)
        // Physical left and right edges must not swap in RTL.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("walls.profile"))
        .accessibilityValue(Text("walls.profile.max_deviation") + Text(verbatim: ": \(formatter.formatMm(Int(peak.rounded())))"))
    }
}
