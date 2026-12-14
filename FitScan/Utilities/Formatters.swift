import Foundation

struct MeasurementFormatterUtil {
    static let shared = MeasurementFormatterUtil()

    func formatMm(_ value: Int) -> String {
        String(format: String(localized: "results.mm"), locale: .current, value)
    }

    func uncertainty(_ mm: Int) -> String {
        String(format: String(localized: "results.uncertainty"), locale: .current, mm)
    }

    func dimension(_ dimension: DimensionMm) -> String {
        guard let value = dimension.valueMm else {
            return String(localized: "walls.not_scanned")
        }
        let base = formatMm(value)
        if let u = dimension.uncertaintyMm {
            return "\(base) \(uncertainty(u))"
        }
        return base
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
