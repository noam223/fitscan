import XCTest
import PDFKit
@testable import FitScan

final class MeasurementTests: XCTestCase {
    func testOlderReadingsHaveUnknownOrigin() throws {
        let old = Data(#"{"valueMm":1802,"uncertaintyMm":4,"confidence":"medium"}"#.utf8)
        let reading = try JSONDecoder().decode(DimensionMm.self, from: old)
        XCTAssertNil(reading.source)
        XCTAssertEqual(reading.uncertaintyMm, 4)
        XCTAssertEqual(reading.confidence, .medium)

        // No isMock on Wall or source on any nested value in the previous document format.
        var wall = Wall(roomId: UUID(), label: "Legacy")
        wall.width = reading
        wall.height = reading
        wall.skirting = .leftInPlace(heightMm: 84, thicknessMm: 12)
        let encoded = try JSONEncoder().encode(wall)
        let restored = try JSONDecoder().decode(Wall.self, from: encoded)
        XCTAssertNil(restored.isMock)
        XCTAssertNil(restored.skirting.source)
        XCTAssertTrue(restored.needsReview)
        XCTAssertEqual(restored.width, reading)
    }

    func testLargeResidualIsNotReportedAsFifteenMillimeters() {
        let value = MeshProfiler().uncertaintyMm(planeRmsMm: 24, coverageRatio: 0.75,
                                                 trackingNormal: true, triangleCount: 4000)
        XCTAssertGreaterThanOrEqual(value, 24)
    }

    func testGoodCoverageDoesNotGetFalseLowFromThinMeshProxy() {
        // Previously min(coverage, triangles/8000) forced ±20 “low” on clean walls.
        let value = MeshProfiler().uncertaintyMm(planeRmsMm: 4, coverageRatio: 0.7,
                                                 trackingNormal: true, triangleCount: 2_200)
        XCTAssertLessThanOrEqual(value, 8)
    }

    func testLiveQualityEncouragesDenserMesh() {
        let thin = LiveScanQuality.live(triangles: 1_300, trackingNormal: true)
        let dense = LiveScanQuality.live(
            LiveScanQuality.Input(triangles: 5_200, trackingNormal: true,
                                  hasWallOutline: true, mirrorRisk: false, boundedEdges: 4)
        )
        XCTAssertLessThan(thin.percent, dense.percent)
        XCTAssertEqual(dense.tipKey, "scan.quality.tip.ready")
        XCTAssertTrue(dense.causeKeys.isEmpty)
    }

    func testLiveQualitySurfacesMirrorAndEdgeCauses() {
        let mirrors = LiveScanQuality.live(
            LiveScanQuality.Input(triangles: 5_200, trackingNormal: true,
                                  hasWallOutline: true, mirrorRisk: true, boundedEdges: 4)
        )
        XCTAssertLessThanOrEqual(mirrors.percent, 48)
        XCTAssertEqual(mirrors.tipKey, "scan.quality.tip.mirrors")
        XCTAssertTrue(mirrors.causeKeys.contains(ScanImprovementTip.avoidMirrors.localizationKey))

        let noOutline = LiveScanQuality.live(
            LiveScanQuality.Input(triangles: 5_200, trackingNormal: true,
                                  hasWallOutline: false, mirrorRisk: false, boundedEdges: nil)
        )
        XCTAssertLessThanOrEqual(noOutline.percent, 55)
        XCTAssertEqual(noOutline.tipKey, "scan.quality.tip.no_outline")
        XCTAssertTrue(noOutline.causeKeys.contains(ScanImprovementTip.scanEdges.localizationKey))
    }

    @MainActor
    func testDemoEditReloadAndExport() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ProjectStore(fileURL: url)
        store.load()
        XCTAssertFalse(store.loadFailed)
        let project = store.seedDemoProject()
        let room = try XCTUnwrap(project.rooms.first)
        var wall = try XCTUnwrap(room.walls.first)
        let original = wall
        wall.applyManualOverride(widthMm: wall.width.valueMm, heightMm: wall.height.valueMm, depthMm: nil)
        XCTAssertEqual(wall, original)
        wall.applyManualOverride(widthMm: wall.width.valueMm, heightMm: 2456, depthMm: wall.depth.valueMm)
        wall.skirting = .leftInPlace(heightMm: 91, thicknessMm: 17)
        wall.skirting.source = .manual
        store.updateWall(projectId: project.id, wall: wall)
        store.addWall(projectId: project.id, roomId: room.id, label: "Pending")

        let reopened = ProjectStore(fileURL: url)
        reopened.load()
        let restored = try XCTUnwrap(reopened.project(id: project.id))
        let saved = try XCTUnwrap(restored.rooms.first?.walls.first)
        XCTAssertEqual(saved.width, original.width)
        XCTAssertEqual(saved.depth, original.depth)
        XCTAssertEqual(saved.height.source, .manual)
        XCTAssertEqual(saved.height.confidence, .low)
        XCTAssertNil(saved.height.uncertaintyMm)
        XCTAssertTrue(saved.isDemo)
        XCTAssertTrue(saved.needsReview)
        XCTAssertEqual(saved.skirting.clearanceHintMm, 17)

        let data = try JSONExportBuilder.data(project: restored)
        let doc = try JSONDecoder().decode(FitScanExportDocument.self, from: data)
        let exported = try XCTUnwrap(doc.project.rooms.first?.walls.first)
        XCTAssertEqual(doc.schemaVersion, 1)
        XCTAssertEqual(doc.project.rooms.first?.walls.count, 2)
        XCTAssertEqual(exported.widthSource, "demo")
        XCTAssertEqual(exported.widthUncertaintyMm, original.width.uncertaintyMm)
        XCTAssertEqual(exported.heightMm, 2456)
        XCTAssertEqual(exported.heightSource, "manual")
        XCTAssertEqual(exported.heightConfidence, "low")
        XCTAssertNil(exported.heightUncertaintyMm)
        XCTAssertEqual(exported.confidence, "low")
        XCTAssertEqual(exported.isMock, true)
        XCTAssertEqual(exported.skirting?.source, "manual")
        XCTAssertEqual(exported.skirting?.clearanceHintMm, 17)
        let pdf = try PDFExportBuilder.build(project: restored)
        XCTAssertEqual(PDFDocument(data: pdf)?.pageCount, 1)
        XCTAssertEqual(JSONExportBuilder.build(project: restored, wallId: saved.id).project.rooms.first?.walls.count, 1)
    }

    @MainActor
    func testUnreadableStoreDoesNotGetOverwritten() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ProjectStore(fileURL: url)
        for json in ["{", #"{"schemaVersion":999,"projects":[]}"#] {
            let original = Data(json.utf8)
            try original.write(to: url)
            store.load()
            XCTAssertTrue(store.loadFailed)
            XCTAssertFalse(store.persist())
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }

    func testHeightBandsAreNotConnected() {
        let plot = ProfilePlot([
            ProfileSample(xMm: 500, deviationMm: 1, heightMm: 300),
            ProfileSample(xMm: 0, deviationMm: -6.4, heightMm: 1200),
            ProfileSample(xMm: 100, deviationMm: 2, heightMm: 300)
        ])
        XCTAssertEqual(plot.bands.map(\.height), [300, 1200])
        XCTAssertEqual(plot.bands.first?.samples.map(\.xMm), [100, 500])
        XCTAssertEqual(plot.limit, 7)
        XCTAssertEqual(plot.peak, 6.4)
    }

}

#if targetEnvironment(simulator)
extension MeasurementTests {
    @MainActor
    func testGuidedDemoAndCancellation() async throws {
        let session = ScanSession()
        XCTAssertTrue(session.usesMockData)
        for scenario in MockScanScenario.allCases {
            session.start()
            session.mockScenario = scenario
            session.beginCapture()
            try await waitForPhase(session) { $0 == .markEdges }
            session.markEdge()
            XCTAssertEqual(session.edgeStep, .bottomRight)
            session.resetEdges()
            XCTAssertEqual(session.edgeStep, .bottomLeft)
            for _ in 0..<4 { session.markEdge() }
            try await waitForPhase(session) { phase in
                if case .finished = phase { return true }
                return false
            }
            guard case .finished(let scan) = session.phase else { return XCTFail("Scan did not finish") }
            XCTAssertTrue(scan.isMock)
            XCTAssertEqual(scan.height.source, .demo)
            XCTAssertEqual(scan.width, scenario.makeResult(duration: 0).width)
            XCTAssertNotNil(scan.width.uncertaintyMm)
        }
        session.start()
        session.beginCapture()
        session.cancel()
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(session.phase, .idle)
    }

    @MainActor
    private func waitForPhase(_ session: ScanSession, until ready: (ScanPhase) -> Bool) async throws {
        for _ in 0..<100 {
            if ready(session.phase) { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Timed out in \(session.phase)")
    }
}
#endif
