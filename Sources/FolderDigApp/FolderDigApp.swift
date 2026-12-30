// MARK: - FolderDigApp.swift
// Entry point. The same executable runs in two modes:
//  - agent:       started by launchd (SMAppService agent) with FOLDERDIG_LAUNCHED_BY_LAUNCHD=1.
//                 Runs the modifier-click event tap and stays resident.
//  - interactive: started by the user. Registers the agent and shows the settings window,
//                 then quits when the window closes. When Sparkle relaunches the app after an
//                 update, it restarts the agent instead and quits.
// Both modes handle the Services menu entry, because Launch Services may route it to either.

import AppKit
import Quartz

enum LaunchMode {
    case agent
    case interactive

    static var current: LaunchMode {
        ProcessInfo.processInfo.environment[SharedConstants.launchedByLaunchdEnvironmentKey] == "1"
            ? .agent : .interactive
    }
}

@main
enum FolderDigMain {
    @MainActor private static var appDelegate: AppDelegate?

    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate(mode: .current)
        appDelegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let mode: LaunchMode
    private let scanner = DirectoryScanner(cache: DirectoryListingCache())
    private lazy var popup = PopupMenuController(scanner: scanner)
    private lazy var settings = SettingsWindowController()
    private var serviceProvider: FinderServiceProvider?
    private var modifierClickMonitor: ModifierClickMonitor?
    private var hasHandledServiceRequest = false
    /// Waits to quit the interactive instance. There is at most one, and a new Services request ends it.
    private var idleQuitTask: Task<Void, Never>?

    /// Delay before the interactive instance shows settings, so that a launch caused by a
    /// Services request goes straight to the popup.
    private static let settingsDelay: Duration = .milliseconds(400)

    init(mode: LaunchMode) {
        self.mode = mode
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppSettings.registerDefaults()
        NSApp.mainMenu = MainMenuBuilder.makeMainMenu()

        let provider = FinderServiceProvider { [weak self] folder in
            self?.handleServiceRequest(for: folder)
        }
        serviceProvider = provider
        NSApp.servicesProvider = provider

        switch mode {
        case .agent:
            AppLog.lifecycle.notice("Started as agent")
            UserDefaults.standard.removeObject(forKey: AppUpdateController.restartsAgentAfterUpdateKey)
            _ = AppUpdateController.shared
            startModifierClickMonitor()
        case .interactive:
            if UserDefaults.standard.bool(forKey: AppUpdateController.restartsAgentAfterUpdateKey) {
                restartAgentAfterUpdate()
                return
            }
            AppLog.lifecycle.notice("Started interactively")
            _ = AppUpdateController.shared
            registerAgent()
            settings.onClose = { [weak self] in
                guard let self, self.hasHandledServiceRequest else {
                    NSApp.terminate(nil)
                    return
                }
                // Something started from the popup, such as Paste Here, may still be running.
                self.terminateWhenIdle()
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.settingsDelay)
                guard let self, !self.hasHandledServiceRequest else { return }
                self.settings.show()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.show()
        return false
    }

    /// Only the agent installs the event tap, so that a click is never handled twice.
    private func startModifierClickMonitor() {
        let monitor = ModifierClickMonitor(
            onFolder: { [weak self] folder in
                self?.showPopup(for: folder)
            },
            onHeldDrag: { [weak self] location in
                self?.popup.pointerDragged(to: location)
            }
        )
        monitor.start()
        modifierClickMonitor = monitor
    }

    /// Shows the popup from the run loop. Both callers run in a main-queue block or task. The menu
    /// runs until it is closed, and a block that has not returned holds up the main queue, which
    /// among other things keeps videos and sounds in the preview from playing.
    private func showPopup(for folder: URL, onClose: (@MainActor @Sendable () -> Void)? = nil) {
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                self?.popup.show(for: folder)
                onClose?()
            }
        }
    }

    /// Sparkle relaunched the app after an update, so the agent (which quit for the update) is
    /// not running. Register it again, which starts the updated agent, then quit.
    private func restartAgentAfterUpdate() {
        UserDefaults.standard.removeObject(forKey: AppUpdateController.restartsAgentAfterUpdateKey)
        AppLog.lifecycle.notice("Relaunched after an update; restarting the agent")
        Task { @MainActor in
            do {
                try await AgentRegistration.reregister()
            } catch {
                AppLog.lifecycle.error("Agent restart failed: \(error.localizedDescription, privacy: .public)")
            }
            NSApp.terminate(nil)
        }
    }

    private func registerAgent() {
        do {
            try AgentRegistration.registerIfNeeded()
        } catch {
            AppLog.lifecycle.error("Agent registration failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func handleServiceRequest(for folder: URL) {
        hasHandledServiceRequest = true
        idleQuitTask?.cancel()
        showPopup(for: folder) { [weak self] in
            guard let self, self.mode == .interactive else { return }
            self.terminateWhenIdle()
        }
    }

    /// Quits the interactive instance once nothing started from the popup needs it: a window
    /// such as Quick Look or a sharing service, or an Open With or Move to Trash request that is
    /// still being sent, or a file being extracted from a ZIP archive or pasted. The settings window
    /// counts as a window too; when no Services request came, closing it quits the app at once.
    private func terminateWhenIdle() {
        idleQuitTask?.cancel()
        idleQuitTask = Task { @MainActor [weak self] in
            var delay = Self.idleQuitDelay
            while true {
                let wasBusy = Self.isWorkingOnFiles
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    // Another Services request came; its popup starts a new wait when it closes.
                    return
                }
                // A request can also come after the wait is over but before this task goes on.
                guard !Task.isCancelled, let self else { return }
                // Check everything again after each wait: work can start while a window is open.
                if wasBusy || Self.isWorkingOnFiles || self.popup.isShowing {
                    delay = Self.idleQuitDelay
                } else if NSApp.windows.contains(where: \.isVisible) {
                    delay = Self.idleQuitPollInterval
                } else {
                    NSApp.terminate(nil)
                    return
                }
            }
        }
    }

    private static var isWorkingOnFiles: Bool {
        ArchiveFileExtractor.isExtracting || FilePaster.isPasting
    }

    private static let idleQuitDelay: Duration = .seconds(1)
    private static let idleQuitPollInterval: Duration = .milliseconds(500)

    // MARK: Quick Look panel controller (found through the responder chain)
    // These NSObject methods are nonisolated; the panel calls them on the main thread.

    override nonisolated func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override nonisolated func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            QuickLookPresenter.shared.beginControl(panel)
        }
    }

    override nonisolated func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            QuickLookPresenter.shared.endControl(panel)
        }
    }
}

/// Invisible main menu (LSUIElement) so that standard key equivalents work in the settings window.
@MainActor
enum MainMenuBuilder {
    static func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: String(localized: "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: String(localized: "Quit folderDig"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        return mainMenu
    }
}
