import XCTest
@testable import SpektoWatch2

final class ChartGestureMathTests: XCTestCase {
    func testPinchLocksToInitialAxisAngle() {
        XCTAssertEqual(
            ChartGestureMath.pinchKind(startVector: CGVector(dx: 10, dy: 40)),
            .verticalPinch
        )
        XCTAssertEqual(
            ChartGestureMath.pinchKind(startVector: CGVector(dx: 40, dy: 10)),
            .horizontalPinch
        )
        XCTAssertEqual(
            ChartGestureMath.pinchKind(startVector: CGVector(dx: 20, dy: 20)),
            .pinch
        )
    }

    func testScaleUsesMagnitudeAndAvoidsZeroWidth() {
        XCTAssertEqual(ChartGestureMath.scale(current: -40, initial: -20), 2)
        XCTAssertEqual(ChartGestureMath.scale(current: 0, initial: 0), 0.02)
    }
}
