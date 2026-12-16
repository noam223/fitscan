import Foundation
import Observation
import simd

/// One end of a saved tape. Positions stay in metres in world space.
struct RulerTrialPoint: Codable, Equatable {
    var x: Float
    var y: Float
    var z: Float
    var hitSource: String
    var cameraDistanceMeters: Float

    var position: SIMD3<Float> { SIMD3(x, y, z) }

    init(position: SIMD3<Float>, hitSource: HitSource, cameraDistanceMeters: Float) {
        x = position.x
        y = position.y
        z = position.z
        self.hitSource = hitSource.rawValue
        self.cameraDistanceMeters = cameraDistanceMeters
    }
}

/// One experiment: the locked tape, the single-frame tape, and an optional reference.
struct RulerTrial: Codable, Identifiable, Equatable {
    var id: UUID
    var createdAt: Date
    var pointA: RulerTrialPoint
    var pointB: RulerTrialPoint
    /// Distance between the latest raw samples, before the median lock.
    var rawMeters: Float
    /// Distance between the median-locked points.
    var filteredMeters: Float
    /// Tape or Measure reading entered by hand. Nil until the trial is compared.
    var referenceMeters: Float?
    var trackingState: String
    var cameraSpeedMetersPerSecond: Float

    var absoluteErrorMeters: Float? {
        guard let referenceMeters else { return nil }
        return filteredMeters - referenceMeters
    }

    var errorPercent: Float? {
        guard let referenceMeters, referenceMeters > 0.0001, let absoluteErrorMeters else { return nil }
        return absoluteErrorMeters / referenceMeters * 100
    }
}

/// `reference ≈ scale * measured + offset`, fitted only from trials that have a reference.
struct RulerScaleFit: Equatable {
    var scale: Float
    var offsetMeters: Float
    var meanErrorMeters: Float
    var standardDeviationMeters: Float
    var count: Int
}

enum RulerCalibrationMath {
    static func meanAndStandardDeviation(_ values: [Float]) -> (mean: Float, standardDeviation: Float)? {
        guard !values.isEmpty else { return nil }
        let mean = values.reduce(0, +) / Float(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(values.count)
        return (mean, sqrt(variance))
    }

    /// Least squares for `reference = scale * measured + offset`. Nil when the span is degenerate.
    static func fitScaleOffset(measured: [Float], reference: [Float]) -> (scale: Float, offset: Float)? {
        guard measured.count == reference.count, measured.count >= 2 else { return nil }
        let n = Float(measured.count)
        let sumX = measured.reduce(0, +)
        let sumY = reference.reduce(0, +)
        let sumXX = measured.reduce(0) { $0 + $1 * $1 }
        let sumXY = zip(measured, reference).reduce(Float(0)) { $0 + $1.0 * $1.1 }
        let denominator = n * sumXX - sumX * sumX
        guard abs(denominator) > 1e-8 else { return nil }
        let scale = (n * sumXY - sumX * sumY) / denominator
        let offset = (sumY - scale * sumX) / n
        return (scale, offset)
    }

    static func corrected(measured: Float, fit: RulerScaleFit) -> Float {
        fit.scale * measured + fit.offsetMeters
    }

    static func fit(trials: [RulerTrial]) -> RulerScaleFit? {
        let paired = trials.compactMap { trial -> (Float, Float)? in
            guard let reference = trial.referenceMeters else { return nil }
            return (trial.filteredMeters, reference)
        }
        guard let line = fitScaleOffset(
            measured: paired.map(\.0),
            reference: paired.map(\.1)
        ) else { return nil }
        let errors = zip(paired.map(\.0), paired.map(\.1)).map { measured, reference in
            corrected(measured: measured, fit: RulerScaleFit(
                scale: line.scale, offsetMeters: line.offset, meanErrorMeters: 0,
                standardDeviationMeters: 0, count: paired.count
            )) - reference
        }
        guard let stats = meanAndStandardDeviation(errors) else { return nil }
        return RulerScaleFit(
            scale: line.scale,
            offsetMeters: line.offset,
            meanErrorMeters: stats.mean,
            standardDeviationMeters: stats.standardDeviation,
            count: paired.count
        )
    }

    static func uncorrectedFit(trials: [RulerTrial]) -> (mean: Float, standardDeviation: Float, count: Int)? {
        let errors = trials.compactMap(\.absoluteErrorMeters)
        guard let stats = meanAndStandardDeviation(errors) else { return nil }
        return (stats.mean, stats.standardDeviation, errors.count)
    }
}

/// Persists ruler trials and the A/B switch for the optional scale correction.
@Observable
@MainActor
final class RulerCalibrationStore {
    static let shared = RulerCalibrationStore()

    private(set) var trials: [RulerTrial] = []
    var scaleCorrectionEnabled = false {
        didSet { UserDefaults.standard.set(scaleCorrectionEnabled, forKey: Self.scaleKey) }
    }

    private static let scaleKey = "ruler.scaleCorrectionEnabled"
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.fileURL = fileURL ?? documents.appendingPathComponent("ruler-calibration.json")
        scaleCorrectionEnabled = UserDefaults.standard.bool(forKey: Self.scaleKey)
        load()
    }

    var uncorrectedSummary: (mean: Float, standardDeviation: Float, count: Int)? {
        RulerCalibrationMath.uncorrectedFit(trials: trials)
    }

    var scaleFit: RulerScaleFit? {
        RulerCalibrationMath.fit(trials: trials)
    }

    func add(_ trial: RulerTrial) {
        trials.insert(trial, at: 0)
        save()
    }

    func updateReference(id: UUID, referenceMeters: Float?) {
        guard let index = trials.firstIndex(where: { $0.id == id }) else { return }
        trials[index].referenceMeters = referenceMeters
        save()
    }

    func delete(id: UUID) {
        trials.removeAll { $0.id == id }
        save()
    }

    func jsonExport() -> String {
        let payload = Export(trials: trials, scaleCorrectionEnabled: scaleCorrectionEnabled, fit: scaleFit)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    func csvExport() -> String {
        var lines = ["id,createdAt,ax,ay,az,aSource,aCameraM,bx,by,bz,bSource,bCameraM,rawM,filteredM,referenceM,errorMm,errorPercent,tracking,speedMps"]
        let formatter = ISO8601DateFormatter()
        for trial in trials {
            let errorMm = trial.absoluteErrorMeters.map { String(format: "%.1f", $0 * 1000) } ?? ""
            let errorPercent = trial.errorPercent.map { String(format: "%.2f", $0) } ?? ""
            let reference = trial.referenceMeters.map { String(format: "%.4f", $0) } ?? ""
            let fields: [String] = [
                trial.id.uuidString,
                formatter.string(from: trial.createdAt),
                Self.num(trial.pointA.x), Self.num(trial.pointA.y), Self.num(trial.pointA.z),
                trial.pointA.hitSource, Self.num(trial.pointA.cameraDistanceMeters),
                Self.num(trial.pointB.x), Self.num(trial.pointB.y), Self.num(trial.pointB.z),
                trial.pointB.hitSource, Self.num(trial.pointB.cameraDistanceMeters),
                Self.num(trial.rawMeters), Self.num(trial.filteredMeters), reference,
                errorMm, errorPercent, trial.trackingState, Self.num(trial.cameraSpeedMetersPerSecond)
            ]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    func writeExport(json: Bool) -> URL? {
        let name = json ? "ruler-trials.json" : "ruler-trials.csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let text = json ? jsonExport() : csvExport()
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private struct Export: Encodable {
        var trials: [RulerTrial]
        var scaleCorrectionEnabled: Bool
        var fit: RulerScaleFit?
    }

    private static func num(_ value: Float) -> String {
        String(format: "%.4f", value)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([RulerTrial].self, from: data) {
            trials = decoded
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(trials) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

extension RulerScaleFit: Codable {}
