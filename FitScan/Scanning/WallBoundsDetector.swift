import Foundation
import simd

/// Finds a wall's corners from the LiDAR mesh alone: the wall face under the reticle, bounded by
/// the floor, the ceiling and the adjoining walls, or by where the wall face ends.
enum WallBoundsDetector {
    struct Detection: Equatable {
        var corners: WallCornerHits
        /// How many of the four edges (left, right, floor, ceiling) met a real surface rather than
        /// the end of the scanned mesh, which stops a few centimetres short of a corner.
        var boundedEdges: Int
        /// Fraction of nearby mesh rejected as depth outliers (mirrors / glass phantoms).
        var rejectedRatio: Float
    }

    static func detect(vertices: [SIMD3<Float>], anchor: SIMD3<Float>, camera: SIMD3<Float>?) -> Detection? {
        let nearby = vertices.filter { simd_distance_squared($0, anchor) < 0.36 }
        guard nearby.count >= 40,
              let local = MeshGeometry.fitPlaneRejectingDepthOutliers(points: nearby, camera: camera)
        else { return nil }

        // Walls are plumb: level the normal so width and height follow gravity.
        var normal = local.plane.normal
        normal.y = 0
        guard simd_length(normal) > 0.95 else { return nil }
        normal = simd_normalize(normal)
        if let camera, simd_dot(normal, camera - anchor) < 0 { normal = -normal }
        let origin = local.plane.project(anchor)
        let up = SIMD3<Float>(0, 1, 0)
        let xAxis = simd_normalize(simd_cross(up, normal))

        var wall: [SIMD2<Float>] = []
        var room: [SIMD3<Float>] = []
        for point in vertices {
            let d = point - origin
            let l = SIMD3(simd_dot(d, xAxis), simd_dot(d, up), simd_dot(d, normal))
            guard abs(l.x) < 4, abs(l.y) < 4 else { continue }
            if abs(l.z) < 0.025 {
                wall.append(SIMD2(l.x, l.y))
            } else if l.z > 0.08, l.z < 1.2 {
                room.append(l)
            }
        }
        guard wall.count >= 80,
              let yRun = run(of: wall.filter { abs($0.x) < 0.5 }.map(\.y), around: 0)
        else { return nil }

        let midLow = yRun.low + (yRun.high - yRun.low) * 0.3
        let midHigh = yRun.high - (yRun.high - yRun.low) * 0.3
        guard let xRun = run(of: wall.filter { $0.y > midLow && $0.y < midHigh }.map(\.x), around: 0)
        else { return nil }

        let inner = room.filter { $0.x > xRun.low + 0.1 && $0.x < xRun.high - 0.1 }
        let floorY = horizontalSurface(inner.filter { $0.y > yRun.low - 0.5 && $0.y < yRun.low + 0.15 }.map(\.y))
        let ceilingY = horizontalSurface(inner.filter { $0.y > yRun.high - 0.15 && $0.y < yRun.high + 0.5 }.map(\.y))

        let sideBand = room.filter { $0.y > midLow && $0.y < midHigh && $0.z < 0.8 }
        let leftX = sideWall(sideBand.filter { $0.x > xRun.low - 0.15 && $0.x < xRun.low + 0.2 }.map(\.x))
        let rightX = sideWall(sideBand.filter { $0.x > xRun.high - 0.2 && $0.x < xRun.high + 0.15 }.map(\.x))

        let left = leftX ?? xRun.low
        let right = rightX ?? xRun.high
        let bottom = floorY ?? yRun.low
        let top = ceilingY ?? yRun.high
        guard right - left > 0.2, top - bottom > 0.3 else { return nil }

        func world(_ x: Float, _ y: Float) -> SIMD3<Float> { origin + xAxis * x + up * y }
        let bounded = [leftX, rightX, floorY, ceilingY].filter { $0 != nil }.count
        return Detection(
            corners: WallCornerHits(
                bottomLeft: world(left, bottom),
                bottomRight: world(right, bottom),
                topRight: world(right, top),
                topLeft: world(left, top)
            ),
            boundedEdges: bounded,
            rejectedRatio: local.rejectedRatio
        )
    }

    /// Extent of the occupied stretch around `seed`, bridging gaps up to `maxGap` so a mirror,
    /// window or socket in the wall doesn't end it.
    static func run(of values: [Float], around seed: Float, bin: Float = 0.05,
                    maxGap: Float = 0.5) -> (low: Float, high: Float)? {
        var counts: [Int: Int] = [:]
        for value in values { counts[Int((value / bin).rounded(.down)), default: 0] += 1 }
        let occupied = Set(counts.filter { $0.value >= 2 }.keys)
        let gapBins = Int((maxGap / bin).rounded())
        let start = Int((seed / bin).rounded(.down))
        guard let seedBin = (0...gapBins).lazy
            .flatMap({ [start - $0, start + $0] })
            .first(where: occupied.contains)
        else { return nil }

        func extend(_ step: Int) -> Int {
            var edge = seedBin, probe = seedBin + step, gap = 0
            while gap <= gapBins {
                if occupied.contains(probe) { edge = probe; gap = 0 } else { gap += 1 }
                probe += step
            }
            return edge
        }
        let lowEdge = Float(extend(-1)) * bin
        let highEdge = Float(extend(1) + 1) * bin
        let inside = values.filter { $0 >= lowEdge && $0 < highEdge }
        guard let low = inside.min(), let high = inside.max() else { return nil }
        return (low, high)
    }

    /// Height of the densest flat layer of points (floor or ceiling), if there is a clear one.
    static func horizontalSurface(_ ys: [Float]) -> Float? {
        guard ys.count >= 25 else { return nil }
        var bins: [Int: [Float]] = [:]
        for y in ys { bins[Int((y / 0.01).rounded(.down)), default: []].append(y) }
        guard let best = bins.values.max(by: { $0.count < $1.count }), best.count >= 15 else { return nil }
        let layer = ys.filter { abs($0 - best[0]) < 0.015 }
        return layer.reduce(0, +) / Float(layer.count)
    }

    /// Position of an adjoining wall: many points sharing one x, rather than furniture spread out.
    static func sideWall(_ xs: [Float]) -> Float? {
        guard xs.count >= 30 else { return nil }
        let sorted = xs.sorted()
        let median = sorted[sorted.count / 2]
        let close = xs.filter { abs($0 - median) <= 0.03 }.count
        return Float(close) >= Float(xs.count) * 0.8 ? median : nil
    }
}
