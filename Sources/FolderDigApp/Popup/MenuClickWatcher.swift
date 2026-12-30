// MARK: - MenuClickWatcher.swift
// CGEvent tap that watches mouse clicks and the Space key while the popup menu is tracking.
// - Releases are reported and passed on. AppKit never sends the action of an item that has a
//   submenu, so PopupMenuController uses this to open a folder when its item itself is clicked.
// - Secondary presses (right button, or ⌃ + left button) are offered to `onSecondaryPress`. When
//   it accepts one, the whole click (press, drags, release) is swallowed so the menu never sees
//   it, and PopupMenuController shows the item's context menu instead.
// - Space without modifier keys is offered to `onSpace`. When it accepts, the key is swallowed until it
//   is released; NSMenu would otherwise choose the highlighted item. Other keys pass through.
// The tap is appended at the tail of the session taps, so clicks the agent's modifier-click tap
// swallows never reach it. It works in both the agent and the interactive instance. Without
// Accessibility permission the tap is not created, and the menu behaves as a plain NSMenu.

import AppKit
import Carbon.HIToolbox

@MainActor
final class MenuClickWatcher {
    private let onRelease: @MainActor (CGEventFlags) -> Void
    private let onSecondaryPress: @MainActor () -> Bool
    private let onSpace: @MainActor () -> Bool
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// The release type that ends a click being swallowed, or `nil` when none is.
    private var swallowedRelease: CGEventType?
    private var isSwallowingSpace = false

    init(
        onRelease: @escaping @MainActor (CGEventFlags) -> Void,
        onSecondaryPress: @escaping @MainActor () -> Bool,
        onSpace: @escaping @MainActor () -> Bool
    ) {
        self.onRelease = onRelease
        self.onSecondaryPress = onSecondaryPress
        self.onSpace = onSpace
    }

    /// Starts watching. Call `stop()` before the watcher is released.
    func start() {
        guard tap == nil else { return }
        let events: [CGEventType] = [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .rightMouseDragged, .rightMouseUp,
            .keyDown, .keyUp,
        ]
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .defaultTap,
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
        swallowedRelease = nil
        isSwallowingSpace = false
    }

    /// Returns `true` to swallow the event.
    fileprivate func handle(type: CGEventType, flags: CGEventFlags) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        case .rightMouseDown:
            forgetMissedRelease(.rightMouseUp)
            return beginSwallowingIfAccepted(until: .rightMouseUp)
        case .leftMouseDown:
            forgetMissedRelease(.leftMouseUp)
            // macOS treats ⌃ + left click as a secondary click.
            guard flags.contains(.maskControl) else { return false }
            return beginSwallowingIfAccepted(until: .leftMouseUp)
        case .rightMouseDragged:
            return swallowedRelease == .rightMouseUp
        case .leftMouseDragged:
            return swallowedRelease == .leftMouseUp
        case .leftMouseUp, .rightMouseUp:
            if swallowedRelease == type {
                swallowedRelease = nil
                return true
            }
            onRelease(flags)
            return false
        default:
            return false
        }
    }

    /// Returns `true` to swallow the key event.
    fileprivate func handleKey(type: CGEventType, code: Int, isRepeat: Bool, flags: CGEventFlags) -> Bool {
        guard code == kVK_Space else { return false }
        if type == .keyUp {
            defer { isSwallowingSpace = false }
            return isSwallowingSpace
        }
        if isRepeat { return isSwallowingSpace }
        isSwallowingSpace = flags.isDisjoint(with: [.maskControl, .maskAlternate, .maskShift, .maskCommand])
            && onSpace()
        return isSwallowingSpace
    }

    /// Called on a press. The awaited release came while the tap was disabled if the same button is
    /// pressed again, or if the other button is pressed while the awaited one is up.
    private func forgetMissedRelease(_ release: CGEventType) {
        guard let awaited = swallowedRelease else { return }
        // The hardware state: this tap keeps the press from the session.
        if awaited == release
            || !CGEventSource.buttonState(.hidSystemState, button: awaited == .rightMouseUp ? .right : .left) {
            swallowedRelease = nil
        }
    }

    private func beginSwallowingIfAccepted(until release: CGEventType) -> Bool {
        guard swallowedRelease == nil, onSecondaryPress() else { return false }
        swallowedRelease = release
        return true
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
    let isKey = type == .keyDown || type == .keyUp
    let keyCode = isKey ? Int(event.getIntegerValueField(.keyboardEventKeycode)) : 0
    let isRepeat = isKey && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
    let swallows = MainActor.assumeIsolated {
        isKey
            ? watcher.handleKey(type: type, code: keyCode, isRepeat: isRepeat, flags: flags)
            : watcher.handle(type: type, flags: flags)
    }
    return swallows ? nil : Unmanaged.passUnretained(event)
}
