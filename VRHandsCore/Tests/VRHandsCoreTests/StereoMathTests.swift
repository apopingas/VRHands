import XCTest
import simd
@testable import VRHandsCore

final class StereoMathTests: XCTestCase {
    func testEyeViewMatrixSeparatesByIPD() {
        let head = matrix_identity_float4x4
        let leftView = StereoMath.eyeViewMatrix(headTransform: head, eye: .left, ipdMeters: 0.063)
        let rightView = StereoMath.eyeViewMatrix(headTransform: head, eye: .right, ipdMeters: 0.063)

        let leftWorld = simd_inverse(leftView).columns.3
        let rightWorld = simd_inverse(rightView).columns.3
        XCTAssertEqual(rightWorld.x - leftWorld.x, 0.063, accuracy: 0.0001)
    }

    func testBarrelDistortionPreservesCenterAndExpandsEdges() {
        let center = SIMD2<Float>(0.5, 0.5)
        let cOut = StereoMath.distortUV(uv: center, center: center, scale: 1.0, k1: 0.22, k2: 0.14)
        XCTAssertEqual(cOut.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(cOut.y, 0.5, accuracy: 0.0001)

        let edge = SIMD2<Float>(0.9, 0.5)
        let eOut = StereoMath.distortUV(uv: edge, center: center, scale: 1.0, k1: 0.22, k2: 0.14)
        XCTAssertGreaterThan(eOut.x, edge.x)
    }

    func testProjectionMatrixFromIntrinsicsValid() {
        var k = matrix_identity_float3x3
        k.columns.0.x = 1000
        k.columns.1.y = 1000
        k.columns.2.x = 640
        k.columns.2.y = 360

        let proj = StereoMath.projectionMatrix(
            intrinsics: k,
            imageSize: SIMD2<Float>(1280, 720),
            viewportSize: SIMD2<Float>(1170, 1080)
        )
        XCTAssertGreaterThan(proj.columns.0.x, 0)
        XCTAssertGreaterThan(proj.columns.1.y, 0)
        XCTAssertEqual(proj.columns.2.w, -1, accuracy: 0.0001)
    }
}
