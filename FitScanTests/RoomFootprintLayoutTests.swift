import XCTest
@testable import FitScan

final class RoomFootprintLayoutTests: XCTestCase {
    private let roomId = UUID()

    private func wall(_ width: Int?, kind: WallKind = .fullWall) -> Wall {
        var wall = Wall(roomId: roomId, label: "W", kind: kind)
        if let width { wall.width = DimensionMm(valueMm: width, uncertaintyMm: 3, confidence: .high) }
        return wall
    }

    func testShapeFollowsWallCount() {
        XCTAssertEqual(RoomFootprintLayout(walls: []).shape, .empty)
        XCTAssertEqual(RoomFootprintLayout(walls: [wall(1800)]).shape, .elevation)
        XCTAssertTrue(RoomFootprintLayout(walls: [wall(1800)]).segments.isEmpty)
        XCTAssertEqual(RoomFootprintLayout(walls: [wall(1800), wall(2400)]).shape, .corner)
        XCTAssertEqual(RoomFootprintLayout(walls: Array(repeating: wall(2000), count: 3)).shape, .open)
        XCTAssertEqual(RoomFootprintLayout(walls: Array(repeating: wall(2000), count: 6)).shape, .closed)
    }

    func testClosedRoomMeetsAtTheFirstCorner() throws {
        let layout = RoomFootprintLayout(walls: [wall(3100), wall(2500), wall(3120), wall(2480)])
        XCTAssertEqual(layout.segments.count, 4)
        XCTAssertEqual(layout.bounds.width, 3120)
        XCTAssertEqual(layout.bounds.height, 2500)
        let first = try XCTUnwrap(layout.segments.first)
        let last = try XCTUnwrap(layout.segments.last)
        XCTAssertEqual(last.end.x, first.start.x, accuracy: 0.001)
        XCTAssertEqual(last.end.y, first.start.y, accuracy: 0.001)
        XCTAssertEqual(layout.segments.map(\.outward.dy), [-1, 0, 1, 0])
    }

    func testExtraWallsShareSidesInOrder() {
        XCTAssertEqual(RoomFootprintLayout.sides(count: 2), [[0], [1]])
        XCTAssertEqual(RoomFootprintLayout.sides(count: 6), [[0, 1], [2, 3], [4], [5]])
    }

    func testUnscannedWallsUseMeasuredMedianAndNichesStayLegible() {
        let lengths = RoomFootprintLayout.lengths([wall(3000), wall(nil), wall(nil, kind: .niche), wall(300)])
        XCTAssertEqual(lengths[1], 3000)
        XCTAssertEqual(lengths[2], 900)
        XCTAssertEqual(lengths[3], 750)
    }

    func testFootprintAspectIsClamped() {
        let layout = RoomFootprintLayout(walls: [wall(4000), wall(600, kind: .niche)])
        XCTAssertEqual(layout.bounds.height / layout.bounds.width, RoomFootprintLayout.aspectRange.lowerBound,
                       accuracy: 0.001)
    }
}
