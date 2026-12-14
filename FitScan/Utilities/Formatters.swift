import Foundation

struct MeasurementFormatterUtil {
    static let shared = MeasurementFormatterUtil()

    func formatMm(_ value: Int) -> String {
        String(format: String(localized: "results.mm"), locale: .current, Int64(value))
    }

    func uncertainty(_ mm: Int) -> String {
        String(format: String(localized: "results.uncertainty"), locale: .current, Int64(mm))
    }

    func dimension(_ dimension: DimensionMm) -> String {
        guard let value = dimension.valueMm else {
            return String(localized: "results.missing")
        }
        let base = formatMm(value)
        if let u = dimension.uncertaintyMm {
            // Keep the numeric run left-to-right inside Hebrew labels, including in PDF.
            return String(format: String(localized: "results.reading"), locale: .current,
                          "\u{2066}\(value) ± \(u)\u{2069}")
        }
        return "\(base) · \(String(localized: "results.unknown"))"
    }
}

/// Shared chart scale for the screen and report. Never connect samples from different heights.
struct ProfilePlot {
    struct Band: Identifiable {
        let height: Double
        let samples: [ProfileSample]
        var id: Double { height }
    }

    let bands: [Band]
    let span: Double
    let peak: Double
    var limit: Int { max(1, Int(ceil(peak))) }

    init(_ samples: [ProfileSample]) {
        let grouped = Dictionary(grouping: samples, by: \.heightMm)
        bands = grouped.keys.sorted().map { height in
            Band(height: height, samples: (grouped[height] ?? []).sorted { $0.xMm < $1.xMm })
        }
        span = max(1, samples.map(\.xMm).max() ?? 0)
        peak = samples.map { abs($0.deviationMm) }.max() ?? 0
    }

    func point(_ sample: ProfileSample, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + rect.width * CGFloat(sample.xMm / span),
                y: rect.midY - rect.height * CGFloat(sample.deviationMm / Double(limit)) / 2)
    }
}

enum DateFormatters {
    static let medium: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.locale = .current
        return f
    }()

    static let iso8601: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}
