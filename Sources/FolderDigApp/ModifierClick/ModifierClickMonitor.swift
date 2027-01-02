// MARK: - ModifierClickMonitor.swift
// Active CGEvent tap (agent only): a right-click with the configured modifier keys on a Finder folder
// is swallowed, so Finder shows no menu, and the popup with the folder's contents opens instead.
// When the keys include ⌃, a ⌃-click (left button) counts as well, because macOS treats it as a
// secondary click. Other clicks pass through untouched. Requires Accessibility permission for all
// apps; access to Finder alone (possible since macOS 27.3) does not allow intercepting clicks.
//
// Long press (optional): a plain left press is passed to Finder and timed. If the button is still
// down and the pointer has not moved when the time is up, and the press is on a Finder folder (Finder
// need not be the active app), Finder gets a synthetic release (so it ends its own click tracking) and the popup opens. Drags
// until the release are swallowed, so Finder never starts a drag, and their positions are reported
// through `onHeldDrag`, so the popup can follow the pointer. The real release passes through:
// the window server routes mouse events to the window that got the press until it sees the
// release, and a swallowed release left Finder receiving drags once the pointer left the menu.

import AppKit
import ApplicationServices

@MainActor
final class ModifierClickMonitor {
    private let onFolder: @MainActor (URL) -> Void
    /// Called with the pointer's position (global, top-left origin) while the button of a long press
    /// that opened the popup is still held.
    private let onHeldDrag: @MainActor (CGPoint) -> Void
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?
    /// `true` between a swallowed rightMouseDown and its rightMouseUp.
    private var isSwallowingRightClick = false
    /// `true` between a swallowed ⌃-leftMouseDown and its leftMouseUp.
    private var isSwallowingLeftClick = false
    /// A plain left press that may become a long press.
    private var longPress = LongPressTracker()
    private var longPressTimer: DispatchWorkItem?
    /// Click count of the pending press, copied into the synthetic release sent to Finder.
    private var longPressClickState: Int64 = 1
    /// `true` after a long press opened the popup, until the button is released.
    private var isSwallowingLongPressDrags = false
    private var hasPromptedForAccessibility = false

    private static let retryInterval: TimeInterval = 3

    init(
        onFolder: @escaping @MainActor (URL) -> Void,
        onHeldDrag: @escaping @MainActor (CGPoint) -> Void
    ) {
        self.onFolder = onFolder
        self.onHeldDrag = onHeldDrag
    }

    var isInstalled: Bool {
        tap != nil
    }

    /// Installs the tap now or, until Accessibility permission is granted, retries periodically.
    func start() {
        let isAnyTriggerOn = AppSettings.modifierClickKeys() != nil || AppSettings.longPressDuration() != nil
        // With access to some apps only, the user has already made a choice; the settings window
        // says what is missing.
        if isAnyTriggerOn, AccessibilityPermission.status == .denied, !hasPromptedForAccessibility {
            hasPromptedForAccessibility = true
            AccessibilityPermission.request()
        }
        guard !installTap() else { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: Self.retryInterval, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in
                guard let self, self.installTap() else { return }
                self.retryTimer?.invalidate()
                self.retryTimer = nil
            }
        }
    }

    private func installTap() -> Bool {
        guard tap == nil else { return true }
        guard AccessibilityPermission.status == .granted else { return false }

        let events: [CGEventType] = [
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
        ]
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: modifierClickTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            AppLog.lifecycle.error("Could not create the modifier-click event tap")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
        AppLog.lifecycle.notice("Modifier-click event tap installed")
        return true
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)

        case .rightMouseDown:
            isSwallowingRightClick = opensPopup(for: event, isControlClick: false)
            return isSwallowingRightClick ? nil : Unmanaged.passUnretained(event)

        case .rightMouseDragged:
            return isSwallowingRightClick ? nil : Unmanaged.passUnretained(event)

        case .rightMouseUp:
            guard isSwallowingRightClick else { return Unmanaged.passUnretained(event) }
            isSwallowingRightClick = false
            return nil

        case .leftMouseDown:
            cancelLongPress()
            isSwallowingLongPressDrags = false
            // Only ⌃-clicks run the hit test here; plain clicks at most start the long-press timer.
            isSwallowingLeftClick = event.flags.contains(.maskControl)
                && opensPopup(for: event, isControlClick: true)
            if isSwallowingLeftClick { return nil }
            beginLongPressIfEnabled(event)
            return Unmanaged.passUnretained(event)

        case .leftMouseDragged:
            if isSwallowingLeftClick { return nil }
            if isSwallowingLongPressDrags {
                onHeldDrag(event.location)
                return nil
            }
            if longPress.isPending, !longPress.move(to: event.location) {
                cancelLongPress()
            }
            return Unmanaged.passUnretained(event)

        case .leftMouseUp:
            cancelLongPress()
            if isSwallowingLongPressDrags {
                // Pass the release on; see the file header.
                isSwallowingLongPressDrags = false
                return Unmanaged.passUnretained(event)
            }
            guard isSwallowingLeftClick else { return Unmanaged.passUnretained(event) }
            isSwallowingLeftClick = false
            return nil

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    // MARK: Long press

    /// Starts timing a left press without modifiers when long press is on.
    private func beginLongPressIfEnabled(_ event: CGEvent) {
        guard ModifierClickKeys.held(in: event.flags).isEmpty,
              let duration = AppSettings.longPressDuration()
        else { return }
        longPress.begin(at: event.location)
        longPressClickState = event.getIntegerValueField(.mouseEventClickState)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.longPressTimerFired() }
        }
        longPressTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func cancelLongPress() {
        longPressTimer?.cancel()
        longPressTimer = nil
        longPress.cancel()
    }

    private func longPressTimerFired() {
        longPressTimer = nil
        guard let location = longPress.origin else { return }
        longPress.cancel()
        // Checking the window's owner first keeps the AX hit test out of every other app. Finder may
        // be in the background: a press on an item of an inactive window does not activate it
        // until the release.
        guard CGEventSource.buttonState(.combinedSessionState, button: .left),
              let finder = FinderItemLocator.finderProcess(at: location),
              let folder = FinderItemLocator.folder(at: location)
        else { return }
        isSwallowingLongPressDrags = true
        endFinderClickTracking(pid: finder, at: location)
        onFolder(folder)
    }

    /// Finder saw the button go down and would keep tracking the press (and start a drag) until the
    /// real release. Send it a matching release now so that it ends its own click and drag
    /// tracking before the popup opens. Posting to Finder's process bypasses the session taps.
    private func endFinderClickTracking(pid: pid_t, at location: CGPoint) {
        guard let release = CGEvent(
            mouseEventSource: nil,
            mouseType: .leftMouseUp,
            mouseCursorPosition: location,
            mouseButton: .left
        ) else { return }
        release.setIntegerValueField(.mouseEventClickState, value: longPressClickState)
        release.postToPid(pid)
    }

    // MARK: Modifier-click

    /// Schedules the popup and returns `true` when the click's modifiers match the settings and it
    /// lands on a Finder folder. A ⌃-click counts only when the configured keys include ⌃.
    private func opensPopup(for event: CGEvent, isControlClick: Bool) -> Bool {
        guard let keys = AppSettings.modifierClickKeys(),
              !isControlClick || keys.contains(.control),
              keys.matches(event.flags),
              let folder = FinderItemLocator.folder(at: event.location)
        else { return false }
        // Show the popup after the callback returns; popUp runs a modal tracking loop.
        let action = onFolder
        DispatchQueue.main.async {
            MainActor.assumeIsolated { action(folder) }
        }
        return true
    }
}

/// C callback of the event tap. The tap's run loop source is on the main run loop.
private func modifierClickTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<ModifierClickMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    // The tap's source runs on the main run loop, so the event never leaves the main thread.
    let input = UncheckedBox(event)
    let result = MainActor.assumeIsolated {
        UncheckedBox(monitor.handle(type: type, event: input.value))
    }
    return result.value
}

private struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// Accessibility (TCC) permission needed by the event tap and the AX hit test.
@MainActor
enum AccessibilityPermission {
    enum Status {
        case granted
        /// Only the apps chosen by the user may be controlled (macOS 27.3 and later).
        case someAppsOnly
        case denied
    }

    /// Since macOS 27.3, `AXIsProcessTrusted()` can also be `true` when only some apps are allowed,
    /// so access to all apps is checked separately.
    static var status: Status {
        guard AXIsProcessTrusted() else { return .denied }
        if #available(macOS 27.3, *) {
            let options = [
                kAXTrustedCheckOptionTargetBundleIdentifier: kAXTrustedCheckTargetAllApplications,
            ] as CFDictionary
            return AXIsProcessTrustedWithOptions(options) ? .granted : .someAppsOnly
        }
        return .granted
    }

    /// Shows the system prompt that adds folderDig to the Accessibility list.
    static func request() {
        var options: [CFString: Any] = ["AXTrustedCheckOptionPrompt" as CFString: true]
        if #available(macOS 27.3, *) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier] = kAXTrustedCheckTargetAllApplications
        }
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// Opens the Accessibility list, called System & App Protection Override since macOS 27.3.
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
