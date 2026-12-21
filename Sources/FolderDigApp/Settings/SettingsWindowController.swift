// MARK: - SettingsWindowController.swift

import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let status = SettingsStatusModel()

    /// Called when the window closes (the interactive instance quits then).
    var onClose: (() -> Void)?

    var isVisible: Bool {
        window?.isVisible ?? false
    }

    func show() {
        status.refresh()
        let window = window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: SettingsView(status: status))
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: hosting)
        window.title = String(localized: "folderDig Settings")
        // Not resizable: SettingsView fixes the content size.
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
