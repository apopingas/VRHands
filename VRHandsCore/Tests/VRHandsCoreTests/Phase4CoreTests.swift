import XCTest
import simd
@testable import VRHandsCore

final class Phase4CoreTests: XCTestCase {
    func testRaycastHitsQuadAndComputesTopLeftUV() {
        let ray = Ray3D(origin: SIMD3<Float>(0, 0, 0), direction: SIMD3<Float>(0, 0, -1))
        let hit = RaycastMath.intersectQuad(
            ray: ray,
            center: SIMD3<Float>(0, 0, -1.2),
            right: SIMD3<Float>(1, 0, 0),
            up: SIMD3<Float>(0, 1, 0),
            width: 0.8,
            height: 0.5
        )
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit!.distance, 1.2, accuracy: 0.001)
        XCTAssertEqual(hit!.uv.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(hit!.uv.y, 0.5, accuracy: 0.001)

        // Top-right corner
        let miss = RaycastMath.intersectQuad(
            ray: Ray3D(origin: .zero, direction: SIMD3<Float>(1, 1, -1)),
            center: SIMD3<Float>(0, 0, -1.2),
            right: SIMD3<Float>(1, 0, 0),
            up: SIMD3<Float>(0, 1, 0),
            width: 0.8,
            height: 0.5
        )
        XCTAssertNil(miss)
    }

    func testCrouchAndStandDetection() {
        var detector = BodyMotionDetector()
        detector.recalibrateNow(currentHeightMeters: 1.70)

        let normalMotion = MotionTelemetry.zero
        // Drop 35 cm briefly (< 0.2s) -> still standing
        _ = detector.update(headPosition: SIMD3<Float>(0, 1.35, 0), telemetry: normalMotion, timestamp: 1.0)
        XCTAssertEqual(detector.state, .standing)

        // Held > 0.2s -> crouching
        let crouchEvents = detector.update(headPosition: SIMD3<Float>(0, 1.35, 0), telemetry: normalMotion, timestamp: 1.25)
        XCTAssertTrue(crouchEvents.contains(.crouching))
        XCTAssertEqual(detector.state, .crouching)

        // Return within 10 cm -> standing
        let standEvents = detector.update(headPosition: SIMD3<Float>(0, 1.65, 0), telemetry: normalMotion, timestamp: 1.6)
        XCTAssertTrue(standEvents.contains(.standing))
        XCTAssertEqual(detector.state, .standing)
    }

    func testJumpDetectionRequiresImpulseFreeFallAndRise() {
        var detector = BodyMotionDetector()
        detector.recalibrateNow(currentHeightMeters: 1.70)

        // Takeoff push-off: accelerometer feels > 1g (gravity (0,-1,0) + userAccel (0,-0.9,0) = 1.9g)
        let impulse = MotionTelemetry(
            userAcceleration: SIMD3<Float>(0, -0.9, 0),
            gravity: SIMD3<Float>(0, -1, 0),
            rotationRate: .zero
        )
        _ = detector.update(headPosition: SIMD3<Float>(0, 1.70, 0), telemetry: impulse, timestamp: 0.0)

        // Free fall: accelerometer feels ~0g (gravity (0,-1,0) + userAccel (0,+0.95,0) = 0.05g)
        let freeFall = MotionTelemetry(
            userAcceleration: SIMD3<Float>(0, 0.95, 0),
            gravity: SIMD3<Float>(0, -1, 0),
            rotationRate: .zero
        )
        // Start free fall
        _ = detector.update(headPosition: SIMD3<Float>(0, 1.80, 0), telemetry: freeFall, timestamp: 0.1)
        // After 0.18s free fall + 12cm rise -> jumping!
        let events = detector.update(headPosition: SIMD3<Float>(0, 1.82, 0), telemetry: freeFall, timestamp: 0.28)
        XCTAssertTrue(events.contains(.jumping))
        XCTAssertEqual(detector.state, .jumping)
    }
}
