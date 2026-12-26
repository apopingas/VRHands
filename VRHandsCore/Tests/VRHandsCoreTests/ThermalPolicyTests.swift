import XCTest
@testable import VRHandsCore

final class ThermalPolicyTests: XCTestCase {
    func testSeriousThermalThrottlesHandsAndBrowser() {
        let nominal = ThermalPolicy.adaptation(for: .nominal)
        let serious = ThermalPolicy.adaptation(for: .serious)
        XCTAssertEqual(nominal.handTrackingHz, 30.0)
        XCTAssertEqual(serious.handTrackingHz, 15.0)
        XCTAssertEqual(serious.browserSnapshotFPS, 5.0)
        XCTAssertLessThan(serious.resolutionScaleCap, nominal.resolutionScaleCap)
    }

    func testCriticalThermalReducesFurther() {
        let serious = ThermalPolicy.adaptation(for: .serious)
        let critical = ThermalPolicy.adaptation(for: .critical)
        XCTAssertLessThan(critical.handTrackingHz, serious.handTrackingHz)
        XCTAssertLessThan(critical.browserSnapshotFPS, serious.browserSnapshotFPS)
        XCTAssertLessThan(critical.resolutionScaleCap, serious.resolutionScaleCap)
    }
}
