import SwiftUI

/// Front view of one wall: width × height box and skirting band. When interactive, each width
/// callout can be dragged to any height and reads the profile-derived width there live.
struct WallElevationSchematic: View {
    typealias Slot = WallBandReadings.Slot

    let wall: Wall
    var interactive = false

    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Callouts moved away from their default height.
    @State private var heights: [Slot: Double] = [:]
    @State private var selected: Slot?
    @State private var dragging: Slot?
    @State private var dragOriginMm: Double?
    @State private var snaps = 0
    @State private var canvasWidth: CGFloat = 0

    private let formatter = MeasurementFormatterUtil.shared
    private let gutter: CGFloat = 112
    private let labelSize = CGSize(width: 100, height: 46)
    private let nudgeMm: Double = 10
    private let adjustMm: Double = 50
    private let snapDistance: CGFloat = 10
    private static let space = "wall-elevation"

    var body: some View {
        if interactive {
            let readings = WallBandReadings(wall: wall)
            VStack(alignment: .leading, spacing: Field.gap) {
                canvas(readings)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(Text("rooms.schematic.elevation"))
                controls(readings)
            }
            .sensoryFeedback(.selection, trigger: snaps)
        } else {
            canvas(nil)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("rooms.schematic.elevation"))
                .accessibilityValue(Text(SchematicText.wallDescription(wall)))
        }
    }

    // MARK: Drawing

    /// Wide walls are drawn a little taller than true so the width lines stay far enough apart to drag.
    private let interactiveMinRatio: CGFloat = 0.9

    /// Tall enough for the box to fill the width left of the label gutter, and for four labels.
    private var interactiveHeight: CGFloat {
        let widthMm = CGFloat(wall.width.valueMm ?? 2400), heightMm = CGFloat(wall.height.valueMm ?? 2400)
        let ratio = min(max(heightMm / max(widthMm, 1), interactiveMinRatio), 2.5)
        return min(max(ElevationFrame.boxWidth(in: canvasWidth, gutter: gutter) * ratio + 50, 280), 440)
    }

    private func canvas(_ readings: WallBandReadings?) -> some View {
        GeometryReader { geo in
            let frame = ElevationFrame(wall: wall, size: geo.size, gutter: readings == nil ? 0 : gutter,
                                       minRatio: readings == nil ? 0.35 : interactiveMinRatio)
            let box = frame.box
            ZStack {
                Group {
                    Rectangle()
                        .fill(wall.kind == .niche ? Field.accent.opacity(0.1) : Color.secondary.opacity(0.06))
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                    if let readings, let cabinet = wall.cabinet {
                        cabinetBody(ClosurePlan(readings: readings, cabinet: cabinet), frame: frame)
                    }
                    if wall.skirting.present {
                        skirting(frame, labelled: readings == nil)
                    }
                    if readings == nil, let band = peakBand, CGFloat(band.height) < CGFloat(frame.heightMm) {
                        profileHint(band, y: frame.y(band.height), box: box)
                    }
                    Path { p in
                        p.addRect(box)
                        p.move(to: CGPoint(x: box.minX - 10, y: box.maxY))
                        p.addLine(to: CGPoint(x: box.maxX + 10, y: box.maxY))
                    }
                    .stroke(SchematicText.stroke(wall), style: wall.hasCompleteDimensions
                            ? StrokeStyle(lineWidth: 2.5, lineJoin: .miter)
                            : StrokeStyle(lineWidth: 2, dash: [6, 5]))
                    dimensions(box)
                    if readings == nil, wall.depth.isMeasured, box.width > 100, box.height > 120 {
                        VStack(spacing: 2) {
                            Text("walls.depth").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            Text(verbatim: formatter.dimension(wall.depth)).font(.caption.monospacedDigit())
                        }
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .environment(\.layoutDirection, direction)
                        .frame(width: box.width - 8)
                        .position(x: box.midX, y: box.minY + 24)
                    }
                }
                .accessibilityHidden(true)
                if let readings {
                    callouts(readings, frame: frame, size: geo.size)
                }
            }
            .coordinateSpace(name: Self.space)
        }
        .frame(height: readings == nil ? 220 : interactiveHeight)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { canvasWidth = $0 }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        // Physical left and right edges must not mirror in RTL.
        .environment(\.layoutDirection, .leftToRight)
    }

    private var peakBand: ProfilePlot.Band? {
        ProfilePlot(wall.profileSamples).bands.max { a, b in
            (a.samples.map { abs($0.deviationMm) }.max() ?? 0) < (b.samples.map { abs($0.deviationMm) }.max() ?? 0)
        }
    }

    private func skirting(_ frame: ElevationFrame, labelled: Bool) -> some View {
        let box = frame.box
        let height = max(CGFloat(wall.skirting.heightMm ?? 80) * frame.scale, 4)
        let band = CGRect(x: box.minX, y: box.maxY - height, width: box.width, height: height)
        let text = wall.skirting.heightMm.map {
            String(localized: "walls.skirting") + " " + formatter.formatMm($0)
        } ?? String(localized: "walls.skirting")
        return ZStack {
            Rectangle().fill(Field.accent.opacity(0.3))
                .frame(width: band.width, height: band.height)
                .position(x: band.midX, y: band.midY)
            if labelled {
                Text(verbatim: text)
                    .font(.caption2.weight(.medium)).foregroundStyle(Field.accent)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .environment(\.layoutDirection, direction)
                    .frame(width: max(box.width - 8, 40), alignment: .trailing)
                    .position(x: box.midX, y: band.minY - 9)
            }
        }
    }

    private func cabinetBody(_ plan: ClosurePlan, frame: ElevationFrame) -> some View {
        let across = frame.box.width / CGFloat(max(frame.widthMm, 1))
        let rect = CGRect(x: frame.box.minX + CGFloat(plan.cabinetLeftMm) * across,
                          y: frame.y(plan.cabinetTopMm),
                          width: CGFloat(plan.cabinetRightMm - plan.cabinetLeftMm) * across,
                          height: CGFloat(plan.cabinetTopMm) * frame.scale)
        return Rectangle()
            .fill(Color.secondary.opacity(0.12))
            .overlay(Rectangle().strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }

    private func profileHint(_ band: ProfilePlot.Band, y: CGFloat, box: CGRect) -> some View {
        let peak = band.samples.map { abs($0.deviationMm) }.max() ?? 0
        let text = String(localized: "walls.profile.max_deviation") + " " + formatter.formatMm(Int(peak.rounded()))
        return ZStack {
            Path { p in
                p.move(to: CGPoint(x: box.minX, y: y))
                p.addLine(to: CGPoint(x: box.maxX, y: y))
            }
            .stroke(peak >= 5 ? Field.amber : Field.accent, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            Text(verbatim: text)
                .font(.caption2.weight(.medium)).foregroundStyle(peak >= 5 ? Field.amber : Color.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .environment(\.layoutDirection, direction)
                .frame(width: max(box.width - 8, 40), alignment: .leading)
                .position(x: box.midX, y: y - 9)
        }
    }

    private func dimensions(_ box: CGRect) -> some View {
        let bottom = box.maxY + 14
        let left = box.minX - 14
        return ZStack {
            Path { p in
                p.move(to: CGPoint(x: box.minX, y: bottom))
                p.addLine(to: CGPoint(x: box.maxX, y: bottom))
                p.move(to: CGPoint(x: left, y: box.minY))
                p.addLine(to: CGPoint(x: left, y: box.maxY))
                for x in [box.minX, box.maxX] {
                    p.move(to: CGPoint(x: x, y: bottom - 4))
                    p.addLine(to: CGPoint(x: x, y: bottom + 4))
                }
                for y in [box.minY, box.maxY] {
                    p.move(to: CGPoint(x: left - 4, y: y))
                    p.addLine(to: CGPoint(x: left + 4, y: y))
                }
            }
            .stroke(Field.accent.opacity(0.7), lineWidth: 1)
            reading(wall.width).frame(width: max(box.width, 120))
                .position(x: box.midX, y: bottom + 14)
            reading(wall.height).frame(width: max(box.height, 120))
                .rotationEffect(.degrees(-90))
                .position(x: left - 14, y: box.midY)
        }
    }

    private func reading(_ dimension: DimensionMm) -> some View {
        Text(verbatim: formatter.dimension(dimension))
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(!dimension.isMeasured ? Color.secondary
                             : dimension.confidence == .low ? Field.amber : Color.primary)
            .lineLimit(1).minimumScaleFactor(0.6)
            .environment(\.layoutDirection, direction)
    }

    // MARK: Width callouts

    private struct Callout: Identifiable {
        let slot: Slot
        let reading: WallBandReadings.Reading
        let lineY: CGFloat
        var labelY: CGFloat
        var id: Slot { slot }
    }

    private func height(_ slot: Slot, _ readings: WallBandReadings) -> Double {
        heights[slot] ?? readings.band(slot)?.heightMm ?? readings.heightMm / 2
    }

    private func liveReading(_ slot: Slot, _ readings: WallBandReadings) -> WallBandReadings.Reading? {
        guard let band = readings.band(slot) else { return nil }
        return heights[slot].map(readings.reading(atHeightMm:)) ?? band.reading
    }

    private func isMoved(_ slot: Slot, _ readings: WallBandReadings) -> Bool {
        guard let height = heights[slot], let band = readings.band(slot) else { return false }
        return abs(height - band.heightMm) >= 0.5
    }

    private func callouts(_ readings: WallBandReadings, frame: ElevationFrame, size: CGSize) -> some View {
        let gain = readings.maxEdgeOffsetMm > 0.5 ? min(8 / CGFloat(readings.maxEdgeOffsetMm), 4) : 0
        let x: (WallBandReadings.Side, Double) -> CGFloat = { side, offset in
            (side == .left ? frame.box.minX : frame.box.maxX) + CGFloat(offset) * gain
        }
        var items = readings.bands.compactMap { band -> Callout? in
            guard let reading = liveReading(band.slot, readings) else { return nil }
            let y = frame.y(reading.heightMm)
            return Callout(slot: band.slot, reading: reading, lineY: y, labelY: y)
        }
        spreadLabels(&items, within: labelSize.height / 2...size.height - labelSize.height / 2)
        let labelLeft = frame.box.maxX + 12

        return ZStack {
            if readings.hasSamples {
                edges(readings, frame: frame, x: x).accessibilityHidden(true)
            }
            ForEach(items) { item in
                line(item, x: x, labelLeft: labelLeft).accessibilityHidden(true)
                Color.clear
                    .frame(width: frame.box.width + 16, height: 24)
                    .contentShape(Rectangle())
                    .position(x: frame.box.midX, y: item.lineY)
                    .gesture(drag(item.slot, readings: readings, frame: frame))
                    .accessibilityHidden(true)
            }
            ForEach(items) { item in
                label(item, readings: readings)
                    .position(x: labelLeft + labelSize.width / 2, y: item.labelY)
                    .onTapGesture { selected = item.slot }
                    .gesture(drag(item.slot, readings: readings, frame: frame))
            }
        }
    }

    /// Pushes labels apart so they never overlap, keeping their order by height.
    private func spreadLabels(_ items: inout [Callout], within range: ClosedRange<CGFloat>) {
        items.sort { $0.lineY > $1.lineY }
        let gap = labelSize.height + 4
        for i in items.indices {
            let floor = i == 0 ? range.upperBound : items[i - 1].labelY - gap
            items[i].labelY = min(items[i].lineY, floor)
        }
        for i in items.indices.reversed() {
            let ceiling = i == items.count - 1 ? range.lowerBound : items[i + 1].labelY + gap
            items[i].labelY = max(items[i].labelY, ceiling)
        }
    }

    private func edges(_ readings: WallBandReadings, frame: ElevationFrame,
                       x: @escaping (WallBandReadings.Side, Double) -> CGFloat) -> some View {
        ZStack {
            ForEach([WallBandReadings.Side.left, .right], id: \.self) { side in
                Path { p in
                    for (i, point) in readings.edge(side).enumerated() {
                        let pt = CGPoint(x: x(side, point.offsetMm), y: frame.y(point.heightMm))
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }
                .stroke(Field.accent, lineWidth: 1.5)
                ForEach(readings.sampled, id: \.heightMm) { band in
                    let offset = side == .left ? band.leftOffsetMm : band.rightOffsetMm
                    Circle().fill(Field.accent)
                        .frame(width: 5, height: 5)
                        .position(x: x(side, offset), y: frame.y(band.heightMm))
                }
            }
        }
    }

    private func line(_ item: Callout, x: (WallBandReadings.Side, Double) -> CGFloat,
                      labelLeft: CGFloat) -> some View {
        let active = dragging == item.slot || selected == item.slot
        let a = CGPoint(x: x(.left, item.reading.leftOffsetMm), y: item.lineY)
        let b = CGPoint(x: x(.right, item.reading.rightOffsetMm), y: item.lineY)
        let color = item.reading.isMeasured ? Field.accent : Color.secondary
        return ZStack {
            Path { p in
                p.move(to: a)
                p.addLine(to: b)
                for end in [a, b] {
                    p.move(to: CGPoint(x: end.x, y: end.y - 5))
                    p.addLine(to: CGPoint(x: end.x, y: end.y + 5))
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: active ? 2.5 : 1.5,
                                              dash: item.reading.isMeasured ? [] : [4, 3]))
            Path { p in
                p.move(to: CGPoint(x: b.x + 2, y: item.lineY))
                p.addLine(to: CGPoint(x: labelLeft, y: item.labelY))
            }
            .stroke(color.opacity(0.6), lineWidth: 1)
        }
    }

    private func widthText(_ reading: WallBandReadings.Reading) -> String {
        let width = formatter.formatMm(Int(reading.widthMm.rounded()))
        return reading.isMeasured ? width : "≈ " + width
    }

    private func heightText(_ reading: WallBandReadings.Reading) -> String {
        String(format: String(localized: "walls.band.at"), locale: .current,
               formatter.formatMm(Int(reading.heightMm.rounded())))
    }

    private func label(_ item: Callout, readings: WallBandReadings) -> some View {
        let active = dragging == item.slot || selected == item.slot
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                Image(systemName: "arrow.up.and.down").font(.system(size: 8, weight: .bold))
                Text(LocalizedStringKey(item.slot.shortLocalizationKey))
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(active ? Field.accent : Color.secondary)
            Text(verbatim: widthText(item.reading))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(item.reading.isMeasured ? Color.primary : Color.secondary)
            Text(verbatim: heightText(item.reading))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .padding(.horizontal, 6)
        .frame(width: labelSize.width, height: labelSize.height, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(active ? Field.accent : Color.secondary.opacity(0.3), lineWidth: active ? 1.5 : 1)
        }
        .environment(\.layoutDirection, direction)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LocalizedStringKey(item.slot.localizationKey)))
        .accessibilityValue(Text(verbatim: accessibilityValue(item.reading)))
        .accessibilityHint(Text("walls.band.a11y.hint"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: nudge(item.slot, by: adjustMm, readings: readings)
            case .decrement: nudge(item.slot, by: -adjustMm, readings: readings)
            @unknown default: break
            }
        }
        .accessibilityAction(named: Text("walls.band.reset")) { reset(item.slot) }
    }

    private func accessibilityValue(_ reading: WallBandReadings.Reading) -> String {
        let status = String(localized: reading.isMeasured ? "walls.band.measured" : "walls.band.estimated")
        return [formatter.formatMm(Int(reading.widthMm.rounded())), heightText(reading), status]
            .joined(separator: ", ")
    }

    // MARK: Interaction

    private func drag(_ slot: Slot, readings: WallBandReadings, frame: ElevationFrame) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if dragging != slot {
                    dragging = slot
                    selected = slot
                    dragOriginMm = height(slot, readings)
                }
                let origin = dragOriginMm ?? height(slot, readings)
                heights[slot] = clamp(origin - Double(value.translation.height / frame.scale), readings)
            }
            .onEnded { _ in
                dragging = nil
                dragOriginMm = nil
                settle(slot, readings: readings, frame: frame)
            }
    }

    private func clamp(_ height: Double, _ readings: WallBandReadings) -> Double {
        min(max(height, 0), readings.heightMm)
    }

    /// Stays at the released height unless it lands close to a band, the skirting or a sampled height.
    private func settle(_ slot: Slot, readings: WallBandReadings, frame: ElevationFrame) {
        guard let height = heights[slot],
              let nearest = readings.snapHeightsMm.min(by: { abs($0 - height) < abs($1 - height) }),
              CGFloat(abs(nearest - height)) * frame.scale <= snapDistance else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { heights[slot] = nearest }
        snaps += 1
    }

    private func nudge(_ slot: Slot, by deltaMm: Double, readings: WallBandReadings) {
        selected = slot
        heights[slot] = clamp(height(slot, readings) + deltaMm, readings)
    }

    private func reset(_ slot: Slot) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { heights[slot] = nil }
    }

    private func controls(_ readings: WallBandReadings) -> some View {
        let slots = readings.bands.map(\.slot)
        let slot = selected.flatMap { slots.contains($0) ? $0 : nil } ?? slots.first ?? .middle
        let current = liveReading(slot, readings)
        return VStack(alignment: .leading, spacing: 8) {
            Picker("walls.band.picker", selection: Binding(get: { slot }, set: { selected = $0 })) {
                ForEach(slots) { Text(LocalizedStringKey($0.shortLocalizationKey)).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(slot.localizationKey)).font(.subheadline.weight(.semibold))
                    if let current {
                        Text(verbatim: widthText(current) + " · " + heightText(current))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                Button { nudge(slot, by: -nudgeMm, readings: readings) } label: {
                    Image(systemName: "chevron.down").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text("walls.band.lower"))
                Button { nudge(slot, by: nudgeMm, readings: readings) } label: {
                    Image(systemName: "chevron.up").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text("walls.band.raise"))
            }
            .buttonStyle(.bordered)
            HStack {
                Text("walls.band.drag_help").font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if slots.contains(where: { isMoved($0, readings) }) {
                    Button("walls.band.reset_all") {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { heights = [:] }
                    }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                }
            }
            if readings.maxEdgeOffsetMm > 0.5 {
                Text("walls.band.exaggerated").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// Maps wall millimetres to points: y grows up from the floor at `box.maxY`.
private struct ElevationFrame {
    let box: CGRect
    let scale: CGFloat
    let widthMm: Double
    let heightMm: Double

    init(wall: Wall, size: CGSize, gutter: CGFloat, minRatio: CGFloat) {
        let widthMm = CGFloat(wall.width.valueMm ?? wall.height.valueMm ?? 2400)
        let heightMm = CGFloat(wall.height.valueMm ?? wall.width.valueMm ?? 2400)
        let ratio = min(max(heightMm / widthMm, minRatio), 2.5)
        let area = CGRect(x: 48, y: 8, width: Self.boxWidth(in: size.width, gutter: gutter),
                          height: max(size.height - 50, 1))
        let height = min(area.height, area.width * ratio)
        let width = height / ratio
        box = CGRect(x: area.midX - width / 2, y: area.maxY - height, width: width, height: height)
        scale = box.height / heightMm
        self.widthMm = Double(widthMm)
        self.heightMm = Double(heightMm)
    }

    static func boxWidth(in width: CGFloat, gutter: CGFloat) -> CGFloat { max(width - 64 - gutter, 1) }

    func y(_ mm: Double) -> CGFloat { box.maxY - CGFloat(mm) * scale }
}
