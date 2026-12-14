import XCTest
@testable import FitScan

final class WallBandReadingsTests: XCTestCase {
    private func samples(at height: Double, left: Double, right: Double, widthMm: Double = 1800) -> [ProfileSample] {
        [ProfileSample(xMm: 0, deviationMm: left, heightMm: height),
         ProfileSample(xMm: widthMm / 2, deviationMm: (left + right) / 2, heightMm: height),
         ProfileSample(xMm: widthMm, deviationMm: right, heightMm: height)]
    }

    private var threeBands: [ProfileSample] {
        samples(at: 180, left: 0, right: 0) + samples(at: 1200, left: -2, right: 2) + samples(at: 2300, left: -4, right: 0)
    }

    func testSkirtingCentreIsItsOwnCallout() throws {
        let readings = WallBandReadings(samples: threeBands, nominalWidthMm: 1800, heightMm: 2400, skirtingMm: 80)
        XCTAssertEqual(readings.bands.map(\.slot), [.skirting, .bottom, .middle, .top])
        let skirting = try XCTUnwrap(readings.band(.skirting))
        XCTAssertEqual(skirting.heightMm, 40)
        XCTAssertEqual(skirting.status, .estimated)
        let bottom = try XCTUnwrap(readings.band(.bottom))
        XCTAssertEqual(bottom.heightMm, 180)
        XCTAssertTrue(bottom.isMeasured)
    }

    func testNoSkirtingCalloutWithoutSkirting() {
        let readings = WallBandReadings(samples: threeBands, nominalWidthMm: 1800, heightMm: 2400)
        XCTAssertEqual(readings.bands.map(\.slot), [.bottom, .middle, .top])
        XCTAssertFalse(readings.snapHeightsMm.contains(40))
    }

    func testSkirtingCalloutStaysCentredWhenSampledInsideSkirting() throws {
        let inside = samples(at: 60, left: 1, right: 1) + threeBands
        let readings = WallBandReadings(samples: inside, nominalWidthMm: 1800, heightMm: 2400, skirtingMm: 100)
        let skirting = try XCTUnwrap(readings.band(.skirting))
        XCTAssertEqual(skirting.heightMm, 50)
        XCTAssertTrue(skirting.isMeasured, "Within tolerance of the 60 mm samples")
        XCTAssertEqual(skirting.widthMm, 1800, accuracy: 0.001)
        XCTAssertEqual(readings.band(.bottom)?.heightMm, 180)
    }

    func testLiveReadingInterpolatesBetweenSampledHeights() {
        let readings = WallBandReadings(samples: threeBands, nominalWidthMm: 1800, heightMm: 2400)
        let between = readings.reading(atHeightMm: 690)
        XCTAssertEqual(between.status, .estimated)
        XCTAssertEqual(between.leftOffsetMm, -1, accuracy: 0.001)
        XCTAssertEqual(between.widthMm, 1802, accuracy: 0.001)

        let onBand = readings.reading(atHeightMm: 1210)
        XCTAssertEqual(onBand.status, .measured)
        XCTAssertEqual(onBand.widthMm, 1804, accuracy: 0.001)
        XCTAssertEqual(onBand.heightMm, 1210)
    }

    func testLiveReadingHoldsBeyondSamplesAndClampsToWall() {
        let readings = WallBandReadings(samples: threeBands, nominalWidthMm: 1800, heightMm: 2400)
        XCTAssertEqual(readings.reading(atHeightMm: 2390).widthMm, 1804, accuracy: 0.001)
        XCTAssertEqual(readings.reading(atHeightMm: 9000).heightMm, 2400)
        XCTAssertEqual(readings.reading(atHeightMm: -50).heightMm, 0)
        XCTAssertEqual(readings.reading(atHeightMm: 0).widthMm, 1800, accuracy: 0.001)
    }

    func testWithoutSamplesEverythingIsEstimatedAtNominalWidth() {
        let readings = WallBandReadings(samples: [], nominalWidthMm: 1500, heightMm: 2400, skirtingMm: 90)
        XCTAssertFalse(readings.hasSamples)
        XCTAssertTrue(readings.bands.allSatisfy { $0.status == .estimated && $0.widthMm == 1500 })
        XCTAssertNil(readings.narrowest)
    }

    func testClosurePlanIncludesSkirtingRow() throws {
        let readings = WallBandReadings(samples: threeBands, nominalWidthMm: 1800, heightMm: 2400, skirtingMm: 80)
        let plan = ClosurePlan(readings: readings, cabinet: CabinetFit(widthMm: 1740, clearanceMm: 5))
        XCTAssertEqual(plan.left.rows.map(\.slot), [.skirting, .bottom, .middle, .top])
        XCTAssertTrue(plan.fits)
        XCTAssertEqual(plan.left.minClosureMm, 25, accuracy: 0.001)
        XCTAssertEqual(plan.left.maxClosureMm, 29, accuracy: 0.001)
    }
}
