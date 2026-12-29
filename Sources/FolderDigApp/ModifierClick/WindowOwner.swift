// MARK: - WindowOwner.swift
// Finds the process that owns the window under a screen point, without asking the app itself.

import AppKit

@MainActor
enum WindowOwner {
    /// The process whose window would receive a click at `point` (global, top-left origin).
    /// Windows that ignore the mouse, such as transparent overlays, are skipped.
    static func process(at point: CGPoint) -> pid_t? {
        // The two coordinate systems share the main display's height as their vertical offset.
        let location = NSPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
        let number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
        guard number > 0,
              let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]]
        else { return nil }
        return windows.first?[kCGWindowOwnerPID as String] as? pid_t
    }
}
