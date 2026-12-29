// MARK: - LongPressTracker.swift

import CoreGraphics

/// Tracks one left-button press that may become a long press: it stays pending while the
/// pointer stays within `tolerance` of where the button went down.
struct LongPressTracker: Sendable {
    /// Points the pointer may move before the press counts as a drag. Smaller than the distance
    /// at which Finder starts a drag, so a drag always cancels the long press first.
    static let movementTolerance: CGFloat = 3

    let tolerance: CGFloat
    private(set) var origin: CGPoint?

    init(tolerance: CGFloat = Self.movementTolerance) {
        self.tolerance = tolerance
    }

    var isPending: Bool {
        origin != nil
    }

    mutating func begin(at location: CGPoint) {
        origin = location
    }

    mutating func cancel() {
        origin = nil
    }

    /// Records a pointer move. Returns `true` while the press is still pending; a move beyond the
    /// tolerance cancels it.
    @discardableResult
    mutating func move(to location: CGPoint) -> Bool {
        guard let origin else { return false }
        if hypot(location.x - origin.x, location.y - origin.y) > tolerance {
            self.origin = nil
            return false
        }
        return true
    }
}
