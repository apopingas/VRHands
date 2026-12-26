import XCTest
@testable import VRHandsCore

final class HandTypesTests: XCTestCase {
    func testJointCountAndBoneConnections() {
        XCTAssertEqual(HandJointName.allCases.count, 21)
        XCTAssertEqual(handBoneConnections.count, 20)
        for (a, b) in handBoneConnections {
            XCTAssertNotEqual(a, b)
        }
    }

    func testVisionCoordinateFlip() {
        let joint = HandJoint2D.fromVision(x: 0.25, y: 0.2, confidence: 0.8)
        XCTAssertEqual(joint.position.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(joint.position.y, 0.8, accuracy: 0.0001)
        XCTAssertTrue(joint.isValid(minConfidence: 0.4))
    }

    func testLowConfidenceJointRejected() {
        let joint = HandJoint2D.fromVision(x: 0.5, y: 0.5, confidence: 0.39)
        XCTAssertFalse(joint.isValid(minConfidence: 0.4))
    }

    func testTotalAccelerationFreeFall() {
        let freeFall = MotionTelemetry(
            userAcceleration: SIMD3<Float>(0, 1.0, 0),
            gravity: SIMD3<Float>(0, -1.0, 0),
            rotationRate: .zero
        )
        XCTAssertEqual(freeFall.totalAccelerationG, 0.0, accuracy: 0.001)
    }
}
