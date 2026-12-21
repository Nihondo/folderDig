// MARK: - ModifierClickMonitor.swift
// Active CGEvent tap (agent only): a right-click with the configured modifier keys on a Finder folder
// is swallowed, so Finder shows no menu, and the popup with the folder's contents opens instead.
// When the keys include ⌃, a ⌃-click (left button) counts as well, because macOS treats it as a
// secondary click. Other clicks pass through untouched. Requires Accessibility permission.

import AppKit
import ApplicationServices

@MainActor
final class ModifierClickMonitor {
    private let onFolder: @MainActor (URL) -> Void
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?
    /// `true` between a swallowed rightMouseDown and its rightMouseUp.
    private var isSwallowingRightClick = false
    /// `true` between a swallowed ⌃-leftMouseDown and its leftMouseUp.
    private var isSwallowingLeftClick = false
    private var hasPromptedForAccessibility = false

    private static let retryInterval: TimeInterval = 3

    init(onFolder: @escaping @MainActor (URL) -> Void) {
        self.onFolder = onFolder
    }

    var isInstalled: Bool {
        tap != nil
    }

    /// Installs the tap now or, until Accessibility permission is granted, retries periodically.
    func start() {
        if AppSettings.modifierClickKeys() != nil, !AXIsProcessTrusted(), !hasPromptedForAccessibility {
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
        guard AXIsProcessTrusted() else { return false }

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
            // Plain clicks leave here after one flag test, without reading the settings.
            isSwallowingLeftClick = event.flags.contains(.maskControl)
                && opensPopup(for: event, isControlClick: true)
            return isSwallowingLeftClick ? nil : Unmanaged.passUnretained(event)

        case .leftMouseDragged:
            return isSwallowingLeftClick ? nil : Unmanaged.passUnretained(event)

        case .leftMouseUp:
            guard isSwallowingLeftClick else { return Unmanaged.passUnretained(event) }
            isSwallowingLeftClick = false
            return nil

        default:
            return Unmanaged.passUnretained(event)
        }
    }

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
    static var isGranted: Bool {
        AXIsProcessTrusted()
    }

    /// Shows the system prompt that adds folderDig to the Accessibility list.
    static func request() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
