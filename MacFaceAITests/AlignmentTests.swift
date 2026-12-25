import XCTest
@testable import MacFaceCore

final class AlignmentTests: XCTestCase {
    func testTiltedReversedEyes() throws {
        let transform = try XCTUnwrap(FaceImageProcessor.alignment(
            Point2(x: 710, y: 460), Point2(x: 510, y: 420), side: 224))
        for (point, x) in [(CGPoint(x: 510, y: 420), 0.31), (CGPoint(x: 710, y: 460), 0.69)] {
            XCTAssertEqual(point.applying(transform).x, x * 224, accuracy: 0.001)
            XCTAssertEqual(point.applying(transform).y, 112, accuracy: 0.001)
        }
    }
}
