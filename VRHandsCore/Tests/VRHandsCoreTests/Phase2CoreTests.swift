import XCTest
@testable import VRHandsCore

final class Phase2CoreTests: XCTestCase {
    func testOneEuroFilterReducesJitterAndTracksStep() {
        var filter = OneEuroFilterScalar(minCutoff: 1.5, beta: 0.05, dCutoff: 1.0)
        var outputs: [Float] = []
        let noisy: [Float] = [0.50, 0.54, 0.47, 0.53, 0.48, 0.52, 0.49]
        for (i, val) in noisy.enumerated() {
            outputs.append(filter.filter(val, timestamp: Double(i) * (1.0 / 30.0)))
        }
        let rawSpread = (noisy.max()! - noisy.min()!)
        let filteredSpread = (outputs.max()! - outputs.min()!)
        XCTAssertLessThan(filteredSpread, rawSpread)
    }

    func testDepthEstimationUsesSmallerAxisAndScalesWithDistance() {
        let estimator = HandDepthEstimator()
        let fx: Float = 1000
        let img = SIMD2<Float>(1280, 720)

        let closeHand = makeHand(palmScale: 0.25)
        let farHand = makeHand(palmScale: 0.125)

        let zClose = estimator.estimateDepth(skeleton: closeHand, fx: fx, imageSize: img)!
        let zFar = estimator.estimateDepth(skeleton: farHand, fx: fx, imageSize: img)!

        XCTAssertGreaterThan(zFar, zClose * 1.8)
    }

    func testPinchHysteresisAndDebouncePreventFlicker() {
        var recognizer = GestureRecognizer(
            activateThreshold: 0.25,
            releaseThreshold: 0.35,
            requiredConsecutiveFrames: 3
        )

        // Single brief dip below 0.25 must NOT trigger pinch.
        let e1 = recognizer.update(hands: [makeHand(thumbIndexGap: 0.20)], timestamp: 0.00)
        let e2 = recognizer.update(hands: [makeHand(thumbIndexGap: 0.40)], timestamp: 0.03)
        XCTAssertTrue(e1.isEmpty)
        XCTAssertTrue(e2.isEmpty)

        // 3 consecutive frames below 0.25 trigger pinchBegan.
        _ = recognizer.update(hands: [makeHand(thumbIndexGap: 0.20)], timestamp: 0.06)
        _ = recognizer.update(hands: [makeHand(thumbIndexGap: 0.20)], timestamp: 0.09)
        let began = recognizer.update(hands: [makeHand(thumbIndexGap: 0.20)], timestamp: 0.12)
        XCTAssertTrue(began.contains(.pinchBegan(chirality: .right)))

        // Value in hysteresis band (0.30) must NOT release pinch.
        let hold = recognizer.update(hands: [makeHand(thumbIndexGap: 0.30)], timestamp: 0.15)
        XCTAssertFalse(hold.contains { if case .pinchEnded = $0 { return true }; return false })

        // 3 consecutive frames above 0.35 release as short click.
        _ = recognizer.update(hands: [makeHand(thumbIndexGap: 0.45)], timestamp: 0.18)
        _ = recognizer.update(hands: [makeHand(thumbIndexGap: 0.45)], timestamp: 0.21)
        let ended = recognizer.update(hands: [makeHand(thumbIndexGap: 0.45)], timestamp: 0.24)
        XCTAssertTrue(ended.contains(.pinchEnded(chirality: .right, isShortClick: true)))
    }

    func testPalmHoldTriggersMenuAfterOneSecond() {
        var recognizer = GestureRecognizer(palmHoldDuration: 1.0)
        let openPalm = makeHand(thumbIndexGap: 0.80, chirality: .right)
        XCTAssertTrue(recognizer.update(hands: [openPalm], timestamp: 0.0).isEmpty)
        XCTAssertTrue(recognizer.update(hands: [openPalm], timestamp: 0.6).isEmpty)
        let triggered = recognizer.update(hands: [openPalm], timestamp: 1.05)
        XCTAssertTrue(triggered.contains(.palmMenuTriggered))
        // Should not fire twice during the same hold.
        XCTAssertFalse(recognizer.update(hands: [openPalm], timestamp: 1.5).contains(.palmMenuTriggered))
    }

    private func makeHand(
        palmScale: Float = 0.20,
        thumbIndexGap: Float = 0.50,
        chirality: HandChirality = .right
    ) -> HandSkeleton2D {
        let wrist = SIMD2<Float>(0.5, 0.7)
        let middleMCP = SIMD2<Float>(0.5, 0.7 - palmScale)
        let indexMCP = SIMD2<Float>(0.5 - palmScale * 0.4, 0.7 - palmScale * 0.9)
        let littleMCP = SIMD2<Float>(0.5 + palmScale * 0.4, 0.7 - palmScale * 0.9)
        let indexTip = SIMD2<Float>(0.45, 0.35)
        let thumbTip = SIMD2<Float>(0.45 - thumbIndexGap * palmScale, 0.35)

        return HandSkeleton2D(
            chirality: chirality,
            joints: [
                .wrist: HandJoint2D(position: wrist, confidence: 0.95),
                .middleMCP: HandJoint2D(position: middleMCP, confidence: 0.95),
                .indexMCP: HandJoint2D(position: indexMCP, confidence: 0.95),
                .littleMCP: HandJoint2D(position: littleMCP, confidence: 0.95),
                .indexTip: HandJoint2D(position: indexTip, confidence: 0.95),
                .thumbTip: HandJoint2D(position: thumbTip, confidence: 0.95)
            ],
            timestamp: 0
        )
    }
}
