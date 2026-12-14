import CoreGraphics
import Foundation

/// Schematic footprint of a room's walls in list order, clockwise from the top-left corner.
/// Wall order and right-angle corners are assumed and sides are stretched to meet, so the
/// geometry is never a dimension: only the wall readings drawn as labels are measured.
struct RoomFootprintLayout {
    enum Shape: Equatable {
        case empty, elevation, corner, open, closed
    }

    struct Segment: Identifiable {
        let wall: Wall
        let start: CGPoint
        let end: CGPoint
        /// Unit vector pointing away from the room interior.
        let outward: CGVector

        var id: UUID { wall.id }
        var isVertical: Bool { outward.dy == 0 }
        var mid: CGPoint { CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2) }
        var length: CGFloat { hypot(end.x - start.x, end.y - start.y) }
    }

    static let aspectRange: ClosedRange<CGFloat> = 0.4...1.25
    /// Keeps a short niche or opening legible next to long walls.
    static let minimumShare: CGFloat = 0.25

    let shape: Shape
    let segments: [Segment]
    let bounds: CGRect
    /// The wall whose height is called out on the footprint.
    let heightWall: Wall?

    init(walls: [Wall]) {
        heightWall = walls.first { $0.height.isMeasured }
        switch walls.count {
        case 0: shape = .empty
        case 1: shape = .elevation
        case 2: shape = .corner
        case 3: shape = .open
        default: shape = .closed
        }
        guard walls.count > 1 else {
            segments = []
            bounds = .zero
            return
        }

        let lengths = Self.lengths(walls)
        let groups = Self.sides(count: walls.count)
        let sideLengths = groups.map { $0.reduce(0) { $0 + lengths[$1] } }
        func longest(_ sides: [Int]) -> CGFloat {
            sides.filter { $0 < groups.count }.map { sideLengths[$0] }.max() ?? 0
        }
        var width = longest([0, 2])
        var height = longest([1, 3])
        if height < width * Self.aspectRange.lowerBound { height = width * Self.aspectRange.lowerBound }
        if height > width * Self.aspectRange.upperBound { width = height / Self.aspectRange.upperBound }

        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: width, y: 0),
                       CGPoint(x: width, y: height), CGPoint(x: 0, y: height)]
        let directions = [CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1),
                          CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: -1)]
        let outwards = [CGVector(dx: 0, dy: -1), CGVector(dx: 1, dy: 0),
                        CGVector(dx: 0, dy: 1), CGVector(dx: -1, dy: 0)]

        var segments: [Segment] = []
        for (side, members) in groups.enumerated() {
            let span = side.isMultiple(of: 2) ? width : height
            let scale = sideLengths[side] > 0 ? span / sideLengths[side] : 0
            let direction = directions[side]
            var point = corners[side]
            for index in members {
                let step = lengths[index] * scale
                let next = CGPoint(x: point.x + direction.dx * step, y: point.y + direction.dy * step)
                segments.append(Segment(wall: walls[index], start: point, end: next, outward: outwards[side]))
                point = next
            }
        }
        self.segments = segments
        bounds = CGRect(x: 0, y: 0, width: width, height: height)
    }

    /// Measured widths, or a placeholder for walls that have no width yet.
    static func lengths(_ walls: [Wall]) -> [CGFloat] {
        let measured = walls.compactMap(\.width.valueMm).sorted()
        let typical = measured.isEmpty ? 2400 : measured[measured.count / 2]
        let raw = walls.map { wall -> CGFloat in
            if let value = wall.width.valueMm { return CGFloat(value) }
            switch wall.kind {
            case .niche, .opening: return CGFloat(min(900, typical))
            case .fullWall, .custom: return CGFloat(typical)
            }
        }
        let floor = (raw.max() ?? 0) * minimumShare
        return raw.map { max($0, floor) }
    }

    /// Wall indices per side: top, right, bottom, left. Extra walls share sides in order.
    static func sides(count: Int) -> [[Int]] {
        let sideCount = min(count, 4)
        var groups: [[Int]] = []
        var next = 0
        for side in 0..<sideCount {
            let size = count / sideCount + (side < count % sideCount ? 1 : 0)
            groups.append(Array(next..<next + size))
            next += size
        }
        return groups
    }
}
