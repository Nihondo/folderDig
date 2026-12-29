// MARK: - LongPressTrackerTests.swift

import CoreGraphics
import XCTest

final class LongPressTrackerTests: XCTestCase {
    func testSmallMovesKeepThePressPending() {
        var tracker = LongPressTracker()
        tracker.begin(at: CGPoint(x: 100, y: 100))

        XCTAssertTrue(tracker.move(to: CGPoint(x: 102, y: 101)))
        XCTAssertTrue(tracker.isPending)
    }

    func testMovingBeyondTheToleranceCancels() {
        var tracker = LongPressTracker()
        tracker.begin(at: CGPoint(x: 100, y: 100))

        XCTAssertFalse(tracker.move(to: CGPoint(x: 104, y: 100)))
        XCTAssertFalse(tracker.isPending)
        XCTAssertFalse(tracker.move(to: CGPoint(x: 100, y: 100)), "A cancelled press does not resume")
    }

    func testToleranceCanBeWidened() {
        var tracker = LongPressTracker(tolerance: 8)
        tracker.begin(at: .zero)

        XCTAssertTrue(tracker.move(to: CGPoint(x: 7, y: 0)))
        XCTAssertFalse(tracker.move(to: CGPoint(x: 9, y: 0)))
    }

    func testCancelEndsThePress() {
        var tracker = LongPressTracker()
        tracker.begin(at: .zero)
        tracker.cancel()

        XCTAssertFalse(tracker.isPending)
        XCTAssertNil(tracker.origin)
    }

    func testHeldKeysAreReadFromFlags() {
        XCTAssertEqual(ModifierClickKeys.held(in: []), [])
        XCTAssertEqual(ModifierClickKeys.held(in: [.maskAlphaShift, .maskNumericPad]), [])
        XCTAssertEqual(ModifierClickKeys.held(in: [.maskCommand, .maskSecondaryFn]), [.command, .function])
    }
}
