// MARK: - PreviewPanelLayoutTests.swift

import CoreGraphics
import XCTest

final class PreviewPanelLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let size = CGSize(width: 300, height: 200)

    private func frame(_ span: ClosedRange<CGFloat>, y: CGFloat = 400, screen: CGRect? = nil) -> CGRect {
        PreviewPanelLayout.frame(size: size, menuSpan: span, pointerY: y, screen: screen ?? self.screen)
    }

    func testPrefersTheRightSide() {
        XCTAssertEqual(frame(400...600), CGRect(x: 608, y: 300, width: 300, height: 200))
    }

    func testUsesTheLeftSideWhenTheRightIsFull() {
        XCTAssertEqual(frame(500...800).origin.x, 192)
    }

    func testUsesTheWiderSideWhenNeitherFits() {
        XCTAssertEqual(frame(200...750).origin.x, 692)
        XCTAssertEqual(frame(250...900).origin.x, 8)
    }

    func testStaysOnTheScreenVertically() {
        XCTAssertEqual(frame(400...600, y: 10).minY, 8)
        XCTAssertEqual(frame(400...600, y: 790).maxY, 792)
    }

    func testUsesTheBoundsOfASecondScreen() {
        let second = CGRect(x: -1200, y: 300, width: 1200, height: 700)

        XCTAssertEqual(frame(-500 ... -200, screen: second).origin.x, -808)
        XCTAssertEqual(frame(-1100 ... -900, y: 300, screen: second).origin, CGPoint(x: -892, y: 308))
    }
}
