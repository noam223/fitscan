import Foundation

/// Wall width at the skirting centre, bottom, middle and top, plus a live reading at any height.
///
/// Assumption: the first and last sample of each height band are read as lateral offsets of the
/// left and right wall edges in the elevation plane (+ = towards the right edge), so a band's clear
/// span is `nominal + right − left`. Heights without samples are interpolated from the sampled ones,
/// held constant beyond them, and marked estimated. Nothing here is a tape measurement.
struct WallBandReadings {
    enum Slot: Int, CaseIterable, Identifiable, Comparable {
        /// Vertical centre of the skirting left in place. Only exists when skirting is present.
        case skirting, bottom, middle, top

        var id: Int { rawValue }

        var localizationKey: String {
            switch self {
            case .skirting: "walls.band.skirting"
            case .bottom: "walls.band.bottom"
            case .middle: "walls.band.middle"
            case .top: "walls.band.top"
            }
        }

        var shortLocalizationKey: String { localizationKey + ".short" }

        static func < (a: Slot, b: Slot) -> Bool { a.rawValue < b.rawValue }

        static func classify(heightMm: Double, wallHeightMm: Double, skirtingMm: Double?) -> Slot {
            if let skirtingMm, heightMm <= skirtingMm { return .skirting }
            let relative = heightMm / max(wallHeightMm, 1)
            if relative < 1.0 / 3 { return .bottom }
            if relative < 2.0 / 3 { return .middle }
            return .top
        }
    }

    enum Side { case left, right }

    enum Status: Equatable { case measured, estimated }

    /// Edge offsets and span at one height.
    struct Reading: Equatable {
        let heightMm: Double
        let status: Status
        let leftOffsetMm: Double
        let rightOffsetMm: Double
        let nominalWidthMm: Double

        var isMeasured: Bool { status == .measured }
        var widthMm: Double { nominalWidthMm + rightOffsetMm - leftOffsetMm }

        func offset(_ side: Side) -> Double { side == .left ? leftOffsetMm : rightOffsetMm }
    }

    struct Band: Identifiable, Equatable {
        let slot: Slot
        let reading: Reading
        /// Largest departure of the face from the straight line between the band's end samples.
        let bowMm: Double

        var id: Slot { slot }
        var heightMm: Double { reading.heightMm }
        var status: Status { reading.status }
        var isMeasured: Bool { reading.isMeasured }
        var leftOffsetMm: Double { reading.leftOffsetMm }
        var rightOffsetMm: Double { reading.rightOffsetMm }
        var widthMm: Double { reading.widthMm }

        func offset(_ side: Side) -> Double { reading.offset(side) }
    }

    struct EdgePoint: Equatable {
        let heightMm: Double
        let offsetMm: Double
    }

    /// A height band with at least two samples, reduced to its end offsets.
    struct Sampled: Equatable {
        let heightMm: Double
        let leftOffsetMm: Double
        let rightOffsetMm: Double
        let bowMm: Double
    }

    /// Bands closer than this to the floor or ceiling are kept, but targets stay this far inside.
    static let edgeMarginMm: Double = 100
    /// A live reading this close to a sampled height reports that band as measured.
    static let sampledToleranceMm: Double = 15

    let nominalWidthMm: Double
    let heightMm: Double
    let skirtingMm: Double?
    /// Every usable sampled band, lowest first.
    let sampled: [Sampled]
    /// Skirting centre (when skirting is present), then bottom, middle, top. Bottom/middle/top sit on
    /// the nearest sampled band of their third; the skirting centre is always at `skirtingMm / 2`.
    let bands: [Band]

    init(wall: Wall) {
        self.init(samples: wall.profileSamples,
                  nominalWidthMm: Double(wall.width.valueMm ?? 0),
                  heightMm: wall.height.valueMm.map(Double.init),
                  skirtingMm: wall.skirting.present ? wall.skirting.heightMm : nil)
    }

    init(samples: [ProfileSample], nominalWidthMm: Double, heightMm: Double?, skirtingMm: Int? = nil) {
        let usable = ProfilePlot(samples).bands.filter { $0.samples.count >= 2 }
        let height = heightMm ?? usable.last.map { max($0.height / 0.85, $0.height + Self.edgeMarginMm) } ?? 2400
        let skirting = skirtingMm.flatMap { $0 > 0 ? min(Double($0), height) : nil }
        self.nominalWidthMm = nominalWidthMm
        self.heightMm = height
        self.skirtingMm = skirting

        let sampled: [Sampled] = usable.compactMap { band in
            guard let first = band.samples.first, let last = band.samples.last else { return nil }
            let run = max(last.xMm - first.xMm, 1)
            let bow = band.samples.map { sample in
                let chord = first.deviationMm + (last.deviationMm - first.deviationMm) * (sample.xMm - first.xMm) / run
                return abs(sample.deviationMm - chord)
            }.max() ?? 0
            return Sampled(heightMm: band.height, leftOffsetMm: first.deviationMm,
                           rightOffsetMm: last.deviationMm, bowMm: bow)
        }
        self.sampled = sampled

        let targets = Self.targets(heightMm: height, skirtingMm: skirting)
        var picked: [Slot: Sampled] = [:]
        for band in sampled {
            let slot = Slot.classify(heightMm: band.heightMm, wallHeightMm: height, skirtingMm: skirting)
            // The skirting callout stays at the skirting centre; samples inside the skirting only feed it.
            guard slot != .skirting, let target = targets[slot] else { continue }
            if let current = picked[slot], abs(current.heightMm - target) <= abs(band.heightMm - target) { continue }
            picked[slot] = band
        }

        bands = targets.keys.sorted().map { slot in
            if let band = picked[slot] {
                return Band(slot: slot,
                            reading: Reading(heightMm: band.heightMm, status: .measured,
                                             leftOffsetMm: band.leftOffsetMm, rightOffsetMm: band.rightOffsetMm,
                                             nominalWidthMm: nominalWidthMm),
                            bowMm: band.bowMm)
            }
            let reading = Self.reading(atHeightMm: targets[slot] ?? height / 2, sampled: sampled,
                                       heightMm: height, nominalWidthMm: nominalWidthMm)
            return Band(slot: slot, reading: reading, bowMm: 0)
        }
    }

    /// Default height of each callout. The skirting centre only exists when skirting is present.
    static func targets(heightMm height: Double, skirtingMm: Double?) -> [Slot: Double] {
        var targets: [Slot: Double] = [
            .bottom: min((skirtingMm ?? 0) + edgeMarginMm, height / 3),
            .middle: height / 2,
            .top: max(height - edgeMarginMm, height * 2 / 3),
        ]
        if let skirtingMm { targets[.skirting] = skirtingMm / 2 }
        return targets
    }

    var measured: [Band] { bands.filter(\.isMeasured) }
    var hasSamples: Bool { !sampled.isEmpty }

    func band(_ slot: Slot) -> Band? { bands.first { $0.slot == slot } }

    /// The span a cabinet has to pass through. Only sampled heights qualify.
    var narrowest: Band? { measured.min { $0.widthMm < $1.widthMm } }

    /// Width difference between the widest and narrowest sampled heights.
    var widthSpreadMm: Double? {
        guard sampled.count >= 2 else { return nil }
        let widths = sampled.map { nominalWidthMm + $0.rightOffsetMm - $0.leftOffsetMm }
        return (widths.max() ?? 0) - (widths.min() ?? 0)
    }

    /// Change in edge offset from the lowest to the highest sampled band (+ = top leans right).
    func lean(_ side: Side) -> Double? {
        guard let low = sampled.first, let high = sampled.last, sampled.count >= 2 else { return nil }
        return side == .left ? high.leftOffsetMm - low.leftOffsetMm : high.rightOffsetMm - low.rightOffsetMm
    }

    /// Largest edge offset at any sampled height.
    var maxEdgeOffsetMm: Double {
        sampled.flatMap { [abs($0.leftOffsetMm), abs($0.rightOffsetMm)] }.max() ?? 0
    }

    /// Edge polyline from floor to ceiling through every sampled band, held constant beyond them.
    func edge(_ side: Side) -> [EdgePoint] {
        Self.edge(side, sampled: sampled, heightMm: heightMm)
    }

    func offset(_ side: Side, atHeightMm height: Double) -> Double {
        Self.interpolate(edge(side), at: height)
    }

    /// Width at any height. Measured only within `sampledToleranceMm` of a sampled band.
    func reading(atHeightMm height: Double) -> Reading {
        Self.reading(atHeightMm: height, sampled: sampled, heightMm: heightMm, nominalWidthMm: nominalWidthMm)
    }

    /// Heights a dragged callout settles on when released close to them.
    var snapHeightsMm: [Double] {
        var heights = Self.targets(heightMm: heightMm, skirtingMm: skirtingMm).values.map { $0 }
        heights += sampled.map(\.heightMm)
        if let skirtingMm { heights.append(skirtingMm) }
        return heights.sorted()
    }

    private static func reading(atHeightMm raw: Double, sampled: [Sampled], heightMm: Double,
                                nominalWidthMm: Double) -> Reading {
        let height = min(max(raw, 0), heightMm)
        if let band = sampled.min(by: { abs($0.heightMm - height) < abs($1.heightMm - height) }),
           abs(band.heightMm - height) <= sampledToleranceMm {
            return Reading(heightMm: height, status: .measured, leftOffsetMm: band.leftOffsetMm,
                           rightOffsetMm: band.rightOffsetMm, nominalWidthMm: nominalWidthMm)
        }
        return Reading(heightMm: height, status: .estimated,
                       leftOffsetMm: interpolate(edge(.left, sampled: sampled, heightMm: heightMm), at: height),
                       rightOffsetMm: interpolate(edge(.right, sampled: sampled, heightMm: heightMm), at: height),
                       nominalWidthMm: nominalWidthMm)
    }

    private static func edge(_ side: Side, sampled: [Sampled], heightMm: Double) -> [EdgePoint] {
        let points = sampled.map {
            EdgePoint(heightMm: $0.heightMm, offsetMm: side == .left ? $0.leftOffsetMm : $0.rightOffsetMm)
        }
        guard let low = points.first, let high = points.last else {
            return [EdgePoint(heightMm: 0, offsetMm: 0), EdgePoint(heightMm: heightMm, offsetMm: 0)]
        }
        return [EdgePoint(heightMm: 0, offsetMm: low.offsetMm)] + points +
            [EdgePoint(heightMm: heightMm, offsetMm: high.offsetMm)]
    }

    static func interpolate(_ points: [EdgePoint], at height: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if height <= first.heightMm { return first.offsetMm }
        if height >= last.heightMm { return last.offsetMm }
        for (a, b) in zip(points, points.dropFirst()) where height <= b.heightMm {
            let span = b.heightMm - a.heightMm
            guard span > 0 else { return b.offsetMm }
            return a.offsetMm + (b.offsetMm - a.offsetMm) * (height - a.heightMm) / span
        }
        return last.offsetMm
    }
}

/// Side closures between a centred cabinet body and the wall edges, keeping the clearance free.
struct ClosurePlan {
    struct Row: Identifiable, Equatable {
        let slot: WallBandReadings.Slot
        let heightMm: Double
        let status: WallBandReadings.Status
        /// Wall edge to cabinet side.
        let gapMm: Double
        /// Gap minus clearance: the closure board width to cut at this height.
        let closureMm: Double

        var id: WallBandReadings.Slot { slot }
    }

    struct Side {
        let side: WallBandReadings.Side
        let rows: [Row]
        var minClosureMm: Double { rows.map(\.closureMm).min() ?? 0 }
        var maxClosureMm: Double { rows.map(\.closureMm).max() ?? 0 }
        /// How far the closure's wall edge departs from straight over the cabinet height.
        var scribeMm: Double { maxClosureMm - minClosureMm }
    }

    let cabinet: CabinetFit
    /// Cabinet sides in nominal wall coordinates: 0 is the nominal left edge.
    let cabinetLeftMm: Double
    let cabinetRightMm: Double
    let cabinetTopMm: Double
    let left: Side
    let right: Side

    init(readings: WallBandReadings, cabinet: CabinetFit) {
        let width = Double(cabinet.widthMm)
        let leftMm = (readings.nominalWidthMm - width) / 2
        let rightMm = leftMm + width
        let topMm = min(Double(cabinet.heightMm ?? Int(readings.heightMm)), readings.heightMm)
        let clearance = Double(cabinet.clearanceMm)
        let inside = readings.bands.filter { $0.heightMm <= topMm }
        func rows(_ side: WallBandReadings.Side) -> [Row] {
            inside.map { band in
                let gap = side == .left
                    ? leftMm - band.leftOffsetMm
                    : readings.nominalWidthMm + band.rightOffsetMm - rightMm
                return Row(slot: band.slot, heightMm: band.heightMm, status: band.status,
                           gapMm: gap, closureMm: gap - clearance)
            }
        }
        self.cabinet = cabinet
        cabinetLeftMm = leftMm
        cabinetRightMm = rightMm
        cabinetTopMm = topMm
        left = Side(side: .left, rows: rows(.left))
        right = Side(side: .right, rows: rows(.right))
    }

    var fits: Bool { left.minClosureMm >= 0 && right.minClosureMm >= 0 }

    /// How much narrower the cabinet must be to keep the clearance on both sides.
    var shortfallMm: Double {
        max(0, -left.minClosureMm) + max(0, -right.minClosureMm)
    }
}
