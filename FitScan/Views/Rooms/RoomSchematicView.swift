import SwiftUI

/// Room outline with measured readings on each wall. Geometry is schematic; numbers are not.
struct RoomSchematicView: View {
    let walls: [Wall]
    var onSelectWall: ((Wall.ID) -> Void)?

    var body: some View {
        let layout = RoomFootprintLayout(walls: walls)
        VStack(alignment: .leading, spacing: Field.gap) {
            Text("rooms.schematic").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            switch layout.shape {
            case .empty:
                placeholder
            case .elevation:
                if let wall = walls.first { elevation(wall) }
            case .corner, .open, .closed:
                RoomFootprintCanvas(layout: layout, onSelectWall: onSelectWall)
            }
            if layout.shape != .empty {
                VStack(alignment: .leading, spacing: 4) {
                    if walls.contains(where: { !$0.width.isMeasured }) {
                        Text("rooms.schematic.unscanned")
                    }
                    Text(layout.shape == .elevation ? LocalizedStringKey("rooms.schematic.elevation.note")
                         : LocalizedStringKey("rooms.schematic.note"))
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .fieldPanel()
    }

    private var placeholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.dashed").font(.title2)
            Text("rooms.schematic.empty").font(.subheadline).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding(Field.inset)
        .frame(maxWidth: .infinity, minHeight: 128)
        .overlay {
            Rectangle().strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        }
        .accessibilityElement(children: .combine)
    }

    private func elevation(_ wall: Wall) -> some View {
        Button {
            onSelectWall?(wall.id)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(wall.label).font(.headline)
                WallElevationSchematic(wall: wall)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onSelectWall == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(SchematicText.wallDescription(wall)))
        .accessibilityHint(Text("rooms.schematic.a11y.open"))
    }
}

private struct RoomFootprintCanvas: View {
    let layout: RoomFootprintLayout
    let onSelectWall: ((Wall.ID) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Reading direction outside the physical drawing, which is always left-to-right.
    @Environment(\.layoutDirection) private var direction
    @State private var drawn = false
    private let formatter = MeasurementFormatterUtil.shared
    private let dimensionOffset: CGFloat = 12
    private let maxNicheDepth: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let plan = SchematicPlan(bounds: layout.bounds, size: geo.size, inset: CGSize(width: 56, height: 56))
            ZStack {
                ForEach(layout.segments) { segment in
                    dimensionLine(segment, plan).stroke(Field.accent.opacity(0.7), lineWidth: 1)
                    wallPath(segment, plan)
                        .trim(from: 0, to: reduceMotion || drawn ? 1 : 0)
                        .stroke(SchematicText.stroke(segment.wall), style: style(segment.wall))
                    if segment.wall.kind == .niche {
                        facePath(segment, plan)
                            .stroke(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .allowsHitTesting(false)
                if let wall = layout.heightWall, plan.rect.width > 120, plan.rect.height > 72 {
                    heightCallout(wall)
                        .frame(maxWidth: plan.rect.width - 24)
                        .position(x: plan.rect.midX, y: plan.rect.midY)
                }
                ForEach(layout.segments) { segment in
                    label(segment, plan)
                }
                ForEach(layout.segments) { segment in
                    target(segment, plan)
                }
            }
            .opacity(reduceMotion || drawn ? 1 : 0.4)
        }
        .frame(height: 264)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        // Physical corners must not mirror in RTL.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(SchematicText.summary(layout)))
        .onAppear {
            guard !reduceMotion, !drawn else { return }
            withAnimation(.easeOut(duration: 0.7)) { drawn = true }
        }
    }

    private func nicheDepth(_ segment: RoomFootprintLayout.Segment, _ plan: SchematicPlan) -> CGFloat {
        guard segment.wall.kind == .niche else { return 0 }
        let scaled = segment.wall.depth.valueMm.map { CGFloat($0) * plan.scale } ?? maxNicheDepth
        return min(max(scaled, 6), maxNicheDepth)
    }

    private func wallPath(_ segment: RoomFootprintLayout.Segment, _ plan: SchematicPlan) -> Path {
        let a = plan.point(segment.start), b = plan.point(segment.end)
        let out = segment.outward
        return Path { p in
            switch segment.wall.kind {
            case .niche:
                let depth = nicheDepth(segment, plan)
                p.move(to: a)
                p.addLine(to: a.moved(out, by: depth))
                p.addLine(to: b.moved(out, by: depth))
                p.addLine(to: b)
            case .opening:
                for end in [a, b] {
                    p.move(to: end.moved(out, by: -5))
                    p.addLine(to: end.moved(out, by: 5))
                }
                p.move(to: a)
                p.addLine(to: b)
            case .fullWall, .custom:
                p.move(to: a)
                p.addLine(to: b)
            }
        }
    }

    private func facePath(_ segment: RoomFootprintLayout.Segment, _ plan: SchematicPlan) -> Path {
        Path { p in
            p.move(to: plan.point(segment.start))
            p.addLine(to: plan.point(segment.end))
        }
    }

    private func style(_ wall: Wall) -> StrokeStyle {
        if !wall.width.isMeasured {
            return StrokeStyle(lineWidth: 2, lineCap: .butt, dash: [6, 5])
        }
        return StrokeStyle(lineWidth: wall.kind == .opening ? 2 : 5, lineCap: .square, lineJoin: .miter)
    }

    private func dimensionLine(_ segment: RoomFootprintLayout.Segment, _ plan: SchematicPlan) -> Path {
        let offset = dimensionOffset + nicheDepth(segment, plan)
        let a = plan.point(segment.start).moved(segment.outward, by: offset)
        let b = plan.point(segment.end).moved(segment.outward, by: offset)
        return Path { p in
            p.move(to: a)
            p.addLine(to: b)
            for end in [a, b] {
                p.move(to: end.moved(segment.outward, by: -4))
                p.addLine(to: end.moved(segment.outward, by: 4))
            }
        }
    }

    private func label(_ segment: RoomFootprintLayout.Segment, _ plan: SchematicPlan) -> some View {
        let wall = segment.wall
        let length = segment.length * plan.scale
        let center = plan.point(segment.mid)
            .moved(segment.outward, by: dimensionOffset + nicheDepth(segment, plan) + 18)
        return VStack(spacing: 0) {
            Text(wall.label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Group {
                if wall.width.isMeasured {
                    Text(verbatim: formatter.dimension(wall.width))
                        .foregroundStyle(wall.needsReview ? Field.amber : Color.primary)
                } else {
                    Text("walls.not_scanned").foregroundStyle(.secondary)
                }
            }
            .font(.caption.monospacedDigit().weight(.medium))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .environment(\.layoutDirection, direction)
        .frame(width: max(length - 4, 56))
        .rotationEffect(segment.isVertical ? .degrees(segment.outward.dx > 0 ? 90 : -90) : .zero)
        .position(center)
        .opacity(reduceMotion || drawn ? 1 : 0)
        .accessibilityHidden(true)
    }

    private func heightCallout(_ wall: Wall) -> some View {
        VStack(spacing: 2) {
            Label("walls.height", systemImage: "arrow.up.and.down")
                .font(.caption2.weight(.semibold)).foregroundStyle(Field.accent)
            Text(verbatim: formatter.dimension(wall.height))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(wall.height.confidence == .low ? Field.amber : Color.primary)
            Text(wall.label).font(.caption2).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .environment(\.layoutDirection, direction)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func target(_ segment: RoomFootprintLayout.Segment, _ plan: SchematicPlan) -> some View {
        let length = max(segment.length * plan.scale, 44)
        Button {
            onSelectWall?(segment.wall.id)
        } label: {
            Color.clear
                .frame(width: segment.isVertical ? 44 : length, height: segment.isVertical ? length : 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onSelectWall == nil)
        .position(plan.point(segment.mid).moved(segment.outward, by: dimensionOffset))
        .accessibilityLabel(Text(SchematicText.wallDescription(segment.wall)))
        .accessibilityHint(onSelectWall == nil ? Text(verbatim: "") : Text("rooms.schematic.a11y.open"))
    }
}

private struct SchematicPlan {
    let bounds: CGRect
    let rect: CGRect
    let scale: CGFloat

    init(bounds: CGRect, size: CGSize, inset: CGSize) {
        self.bounds = bounds
        let available = CGSize(width: max(size.width - 2 * inset.width, 1),
                               height: max(size.height - 2 * inset.height, 1))
        scale = min(available.width / max(bounds.width, 1), available.height / max(bounds.height, 1))
        let fitted = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        rect = CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2,
                      width: fitted.width, height: fitted.height)
    }

    func point(_ p: CGPoint) -> CGPoint {
        CGPoint(x: rect.minX + (p.x - bounds.minX) * scale, y: rect.minY + (p.y - bounds.minY) * scale)
    }
}

enum SchematicText {
    static func stroke(_ wall: Wall) -> Color {
        if !wall.isScanned { return .secondary }
        return wall.needsReview ? Field.amber : .primary
    }

    static func wallDescription(_ wall: Wall) -> String {
        let formatter = MeasurementFormatterUtil.shared
        var parts = [wall.label, String(localized: String.LocalizationValue(wall.kind.localizationKey))]
        guard wall.isScanned else {
            parts.append(String(localized: "walls.not_scanned"))
            return parts.joined(separator: ", ")
        }
        let readings: [(String.LocalizationValue, DimensionMm)] = [
            ("walls.width", wall.width), ("walls.height", wall.height), ("walls.depth", wall.depth)
        ]
        for (name, dimension) in readings where dimension.isMeasured {
            parts.append(String(localized: name) + " " + formatter.dimension(dimension))
        }
        if wall.skirting.present, let height = wall.skirting.heightMm {
            parts.append(String(localized: "walls.skirting") + " " + formatter.formatMm(height))
        }
        if wall.needsReview { parts.append(String(localized: "rooms.check")) }
        return parts.joined(separator: ", ")
    }

    static func summary(_ layout: RoomFootprintLayout) -> String {
        let shape: String = switch layout.shape {
        case .corner: String(localized: "rooms.schematic.shape.corner")
        case .open: String(localized: "rooms.schematic.shape.open")
        default: String(localized: "rooms.schematic.shape.closed")
        }
        return String(format: String(localized: "rooms.schematic.a11y"), locale: .current,
                      Int64(layout.segments.count), shape)
    }
}

private extension CGPoint {
    func moved(_ vector: CGVector, by distance: CGFloat) -> CGPoint {
        CGPoint(x: x + vector.dx * distance, y: y + vector.dy * distance)
    }
}
