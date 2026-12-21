// MARK: - AppUpdateController.swift
// Sparkle updater shared by the whole app. Ported from PopSnip's AppUpdateController
// (PopSnip/Sources/PopSnipApp/Update/AppUpdateController.swift), adding automatic downloads and
// the agent restart after an update.
//
// The launchd agent is the resident process, so its updater runs the scheduled checks. After an
// update Sparkle relaunches the app through Launch Services, which starts the interactive mode,
// not the agent. `updaterWillRelaunchApplication(_:)` therefore leaves a flag, and the relaunched
// instance restarts the agent and quits (see AppDelegate).

import Combine
import Foundation
import Sparkle

@MainActor
final class AppUpdateController: NSObject, ObservableObject {
    static let shared = AppUpdateController()

    /// Set just before Sparkle relaunches the app after installing an update.
    nonisolated static let restartsAgentAfterUpdateKey = "restartsAgentAfterUpdate"

    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var lastUpdateCheckDate: Date?
    @Published private(set) var automaticallyChecksForUpdates = false
    @Published private(set) var automaticallyDownloadsUpdates = false

    private var controller: SPUStandardUpdaterController!

    private var updater: SPUUpdater {
        controller.updater
    }

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates
        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$canCheckForUpdates)
        updater.publisher(for: \.lastUpdateCheckDate)
            .receive(on: DispatchQueue.main)
            .assign(to: &$lastUpdateCheckDate)
    }

    /// Starts a user-initiated check, which shows Sparkle's progress and result windows.
    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    func setAutomaticallyChecksForUpdates(_ isEnabled: Bool) {
        updater.automaticallyChecksForUpdates = isEnabled
        automaticallyChecksForUpdates = isEnabled
    }

    func setAutomaticallyDownloadsUpdates(_ isEnabled: Bool) {
        updater.automaticallyDownloadsUpdates = isEnabled
        automaticallyDownloadsUpdates = isEnabled
    }

    /// Whether the app may download and install updates without asking (`SUAllowsAutomaticUpdates`).
    var allowsAutomaticUpdates: Bool {
        updater.allowsAutomaticUpdates
    }
}

extension AppUpdateController: SPUUpdaterDelegate {
    nonisolated func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        UserDefaults.standard.set(true, forKey: Self.restartsAgentAfterUpdateKey)
    }
}

extension AppUpdateController: SPUStandardUserDriverDelegate {
    /// folderDig has no Dock icon or menu bar item, so Sparkle's standard alert, shown without
    /// taking focus for scheduled checks, is the reminder. Declaring support silences Sparkle's
    /// warning for background apps.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool {
        true
    }
}
