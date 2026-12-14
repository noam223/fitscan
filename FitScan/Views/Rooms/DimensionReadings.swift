import SwiftUI

struct DimensionReadings: View {
    let width: DimensionMm
    let height: DimensionMm
    let depth: DimensionMm

    var body: some View {
        VStack(alignment: .leading, spacing: Field.gap) {
            HStack {
                Label("results.dimensions", systemImage: "ruler")
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
                FieldScale().frame(maxWidth: 100)
            }
            .foregroundStyle(Field.mint)
            reading("walls.width", width)
            Divider().overlay(.white.opacity(0.25))
            reading("walls.height", height)
            if depth.isMeasured {
                Divider().overlay(.white.opacity(0.25))
                reading("walls.depth", depth)
            }
        }
        .foregroundStyle(.white)
        .fieldPanel(dark: true)
    }

    private func reading(_ title: LocalizedStringKey, _ dimension: DimensionMm) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(Field.caption).foregroundStyle(.white.opacity(0.82))
            if let value = dimension.valueMm {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        valueLabel(value)
                        uncertaintyLabel(dimension)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) {
                        valueLabel(value)
                        uncertaintyLabel(dimension)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: dimension.confidence == .low ? "exclamationmark.triangle.fill" : "waveform")
                        .accessibilityHidden(true)
                    Text("\(dimension.sourceLabel) · \(String(localized: "walls.confidence")): \(dimension.confidenceLabel)")
                }
                .font(Field.caption)
                .foregroundStyle(dimension.confidence == .low ? Color(red: 1, green: 0.8, blue: 0.45) : Field.mint)
            } else {
                Text("results.missing").font(.title3)
            }
        }.accessibilityElement(children: .combine)
    }

    private func valueLabel(_ value: Int) -> some View {
        Text(verbatim: String(value))
            .font(Field.reading).lineLimit(1).minimumScaleFactor(0.65)
    }

    private func uncertaintyLabel(_ dimension: DimensionMm) -> some View {
        Group {
            if let error = dimension.uncertaintyMm {
                Text(verbatim: "\u{2066}\(MeasurementFormatterUtil.shared.uncertainty(error))\u{2069}")
            } else {
                Text("results.unit") + Text(verbatim: " · ") + Text("results.unknown")
            }
        }
        .font(.title3.weight(.medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.94))
    }
}

struct MillimeterField: View {
    let label: LocalizedStringKey
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Field.caption).foregroundStyle(.secondary)
            HStack {
                TextField(label, text: $text)
                    .font(.title2.monospacedDigit())
                    .keyboardType(.numberPad)
                    .frame(minHeight: 44)
                    .accessibilityLabel(Text(label) + Text(verbatim: ", ") + Text("results.unit"))
                Text("results.unit").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
    }
}
