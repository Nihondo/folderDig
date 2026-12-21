// MARK: - MenuClickWatcher.swift
// Listen-only CGEvent tap that reports mouse-button releases while the popup menu is tracking.
// AppKit never sends the action of an item that has a submenu, so PopupMenuController uses this
// to open a folder when its item itself is clicked. It works in both the agent and the
// interactive instance. Without Accessibility permission the tap is not created, and folder
// items only open their submenu, as before.

import AppKit

@MainActor
final class MenuClickWatcher {
    private let onRelease: @MainActor (CGEventFlags) -> Void
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    init(onRelease: @escaping @MainActor (CGEventFlags) -> Void) {
        self.onRelease = onRelease
    }

    /// Starts reporting releases. Call `stop()` before the watcher is released.
    func start() {
        guard tap == nil else { return }
        let events: [CGEventType] = [.leftMouseUp, .rightMouseUp]
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: menuClickWatcherCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            AppLog.popup.debug("Menu click watcher unavailable (no Accessibility permission)")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        // Common modes include the event-tracking mode that menu tracking runs in.
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CFMachPortInvalidate(tap)
        self.tap = nil
        runLoopSource = nil
    }

    fileprivate func handle(type: CGEventType, flags: CGEventFlags) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        case .leftMouseUp, .rightMouseUp:
            onRelease(flags)
        default:
            break
        }
    }
}

/// C callback of the tap. Its run loop source is on the main run loop.
private func menuClickWatcherCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let watcher = Unmanaged<MenuClickWatcher>.fromOpaque(userInfo).takeUnretainedValue()
    let flags = event.flags
    MainActor.assumeIsolated {
        watcher.handle(type: type, flags: flags)
    }
    return Unmanaged.passUnretained(event)
}
