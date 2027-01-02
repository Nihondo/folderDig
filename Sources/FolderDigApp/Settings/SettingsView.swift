// MARK: - SettingsView.swift
// Settings window content: a sidebar of panes (status, ways to open the popup, popup menu contents,
// updates, about).

import ServiceManagement
import SwiftUI

@MainActor
@Observable
final class SettingsStatusModel {
    private(set) var agentStatus: SMAppService.Status = .notRegistered
    private(set) var accessibilityStatus: AccessibilityPermission.Status = .denied
    private(set) var lastError: String?

    func refresh() {
        agentStatus = AgentRegistration.status
        accessibilityStatus = AccessibilityPermission.status
    }

    func requestAccessibility() {
        AccessibilityPermission.request()
        AccessibilityPermission.openSettings()
    }

    func reregisterAgent() {
        Task {
            do {
                try await AgentRegistration.reregister()
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
            refresh()
        }
    }

    func openLoginItemsSettings() {
        AgentRegistration.openLoginItemsSettings()
    }

    var agentStatusText: String {
        switch agentStatus {
        case .enabled: String(localized: "Running")
        case .requiresApproval: String(localized: "Needs approval in Login Items")
        case .notRegistered: String(localized: "Not registered")
        case .notFound: String(localized: "Not found")
        @unknown default: String(localized: "Unknown")
        }
    }

    var accessibilityStatusText: String {
        switch accessibilityStatus {
        case .granted: String(localized: "Allowed")
        case .someAppsOnly: String(localized: "Some apps only")
        case .denied: String(localized: "Not allowed")
        }
    }

    /// How to allow all apps, or `nil` when nothing needs explaining. Before macOS 27.3 there is
    /// only one switch. Since then macOS shows no prompt, and access to some apps cannot be widened
    /// in place: the app must be removed from the list and added again (checked on 27.3.1).
    var accessibilityHint: LocalizedStringKey? {
        guard #available(macOS 27.3, *) else { return nil }
        switch accessibilityStatus {
        case .granted:
            return nil
        case .someAppsOnly:
            return "Access to Finder alone is not enough. Click “Allow Accessibility…”, select folderDig in the list and remove it with “−”. Then add it again with “+” and choose “Override System Protections”."
        case .denied:
            return "Click “Allow Accessibility…”, then click “+” below the list, choose folderDig and “Override System Protections”. Access through “Choose Apps” is not enough, even for Finder."
        }
    }
}

/// A page of the settings window, listed in the sidebar.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case opening
    case popupMenu
    case updates
    case about

    /// The pane itself, so that `List(selection:)` binds to `SettingsPane?`.
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .opening: "Opening"
        case .popupMenu: "Popup Menu"
        case .updates: "Updates"
        case .about: "About folderDig"
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .opening: "cursorarrow.click"
        case .popupMenu: "filemenu.and.selection"
        case .updates: "arrow.triangle.2.circlepath"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @State var status: SettingsStatusModel
    @ObservedObject private var updates = AppUpdateController.shared

    @AppStorage("settingsPane") private var selectedPane = SettingsPane.general
    @AppStorage(AppSettings.Key.popupMaxItemsPerFolder) private var popupMaxItems = AppSettings.Default
        .popupMaxItemsPerFolder
    @AppStorage(AppSettings.Key.showsHiddenFiles) private var showsHiddenFiles = AppSettings.Default.showsHiddenFiles
    @AppStorage(AppSettings.Key.foldersFirst) private var foldersFirst = AppSettings.Default.foldersFirst
    @AppStorage(AppSettings.Key.sortOrder) private var sortOrder = AppSettings.Default.sortOrder
    @AppStorage(AppSettings.Key.showsDates) private var showsDates = AppSettings.Default.showsDates
    @AppStorage(AppSettings.Key.showsIcons) private var showsIcons = AppSettings.Default.showsIcons
    @AppStorage(AppSettings.Key.showsOpenFolderItem) private var showsOpenFolderItem = AppSettings.Default
        .showsOpenFolderItem
    @AppStorage(AppSettings.Key.showsParentFolderItem) private var showsParentFolderItem = AppSettings.Default
        .showsParentFolderItem
    @AppStorage(AppSettings.Key.showsImagePreviews) private var showsImagePreviews = AppSettings.Default
        .showsImagePreviews
    @AppStorage(AppSettings.Key.modifierClickEnabled) private var isModifierClickEnabled = AppSettings.Default
        .modifierClickEnabled
    @AppStorage(AppSettings.Key.modifierClickKeys) private var modifierClickKeysRaw = AppSettings.Default
        .modifierClickKeys.rawValue
    @AppStorage(AppSettings.Key.longPressEnabled) private var isLongPressEnabled = AppSettings.Default
        .longPressEnabled
    @AppStorage(AppSettings.Key.longPressDuration) private var longPressDuration = AppSettings.Default
        .longPressDuration

    var body: some View {
        // A plain sidebar list beside the pane. NavigationSplitView did not keep its column width
        // in this fixed-size window and truncated the pane names.
        HStack(spacing: 0) {
            List(SettingsPane.allCases, selection: paneSelection) { pane in
                Label(pane.title, systemImage: pane.systemImage)
            }
            .listStyle(.sidebar)
            .frame(width: 220)
            Divider()
            Form {
                paneContent(selectedPane)
            }
            .formStyle(.grouped)
        }
        .frame(width: 740, height: 420)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status.refresh()
        }
    }

    /// The sidebar's selection; deselecting keeps the current pane.
    private var paneSelection: Binding<SettingsPane?> {
        Binding(
            get: { selectedPane },
            set: { pane in
                if let pane { selectedPane = pane }
            }
        )
    }

    @ViewBuilder
    private func paneContent(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general: generalPane
        case .opening: openingPane
        case .popupMenu: popupMenuPane
        case .updates: updatesPane
        case .about: aboutPane
        }
    }

    @ViewBuilder
    private var generalPane: some View {
        Section("Status") {
            LabeledContent("Background agent") {
                HStack {
                    statusDot(status.agentStatus == .enabled)
                    Text(status.agentStatusText)
                }
            }
            HStack {
                Spacer()
                Button("Open Login Items Settings…") { status.openLoginItemsSettings() }
                Button("Re-register Agent") { status.reregisterAgent() }
            }
            if let error = status.lastError {
                Text(error).foregroundStyle(.red).font(.callout)
            }
        }
    }

    @ViewBuilder
    private var popupMenuPane: some View {
        Section {
            Stepper(value: $popupMaxItems, in: AppSettings.Range.popupMaxItemsPerFolder, step: 50) {
                LabeledContent("Items per folder", value: "\(popupMaxItems)")
            }
            Toggle("Show icons", isOn: $showsIcons)
            Toggle("Show “..” to go to the parent folder", isOn: $showsParentFolderItem)
            Toggle("Show “Open” item for each folder", isOn: $showsOpenFolderItem)
        } footer: {
            Text("Without the “Open” item, open a folder by clicking its item in the list.")
                .foregroundStyle(.secondary)
        }
        Section("Listing") {
            Picker("Sort by", selection: $sortOrder) {
                Text("Name").tag(ListingSortOrder.name)
                Text("Date Modified").tag(ListingSortOrder.dateModified)
                Text("Date Added").tag(ListingSortOrder.dateAdded)
            }
            Toggle("Show dates", isOn: $showsDates)
                .disabled(sortOrder == .name)
            Toggle("Show hidden files", isOn: $showsHiddenFiles)
            Toggle("Show folders first", isOn: $foldersFirst)
        }
        Section {
            Toggle("Preview images automatically", isOn: $showsImagePreviews)
        } header: {
            Text("Preview")
        } footer: {
            Text("Press Space on a file in the popup to show or hide its preview. When this is on, images are also previewed when the pointer rests on them.")
                .foregroundStyle(.secondary)
        }
    }

    private var modifierClickKeys: ModifierClickKeys {
        ModifierClickKeys(rawValue: modifierClickKeysRaw)
    }

    /// Every way to open the popup, with the permission the click triggers share.
    @ViewBuilder
    private var openingPane: some View {
        Section {
            Toggle("Use modifier-click", isOn: $isModifierClickEnabled)
            LabeledContent("Modifier key") {
                HStack(spacing: 12) {
                    keyCheckbox("⌃", help: "Control", key: .control)
                    keyCheckbox("⌥", help: "Option", key: .option)
                    keyCheckbox("⇧", help: "Shift", key: .shift)
                    keyCheckbox("⌘", help: "Command", key: .command)
                    keyCheckbox("fn", help: "Function", key: .function)
                }
                .toggleStyle(.checkbox)
            }
            .disabled(!isModifierClickEnabled)
            LabeledContent("Shortcut") {
                if modifierClickKeys.isEmpty {
                    Text("Choose at least one key.").foregroundStyle(.orange)
                } else {
                    Text("\(modifierClickKeys.displayString) + Right-Click")
                }
            }
            .disabled(!isModifierClickEnabled)
        } header: {
            Text("Modifier-Click")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Hold the keys and right-click a folder or ZIP archive (or a window's background) in Finder to show its contents instead of Finder's menu.")
                if modifierClickKeys.contains(.control) {
                    Text("With ⌃, a ⌃-click (without the right button) also shows the contents.")
                }
            }
            .foregroundStyle(.secondary)
        }

        Section {
            Toggle("Open with a long press", isOn: $isLongPressEnabled)
            Stepper(value: $longPressDuration, in: AppSettings.Range.longPressDuration, step: 0.1) {
                LabeledContent("Hold time") {
                    Text("\(longPressDuration.formatted(.number.precision(.fractionLength(1)))) s")
                }
            }
            .disabled(!isLongPressEnabled)
        } header: {
            Text("Long Press")
        } footer: {
            Text("Hold the left button on a folder or ZIP archive (or a window's background) in Finder to show its contents. Releasing sooner, or moving the pointer, clicks or drags as usual. Avoid pausing before a drag.")
                .foregroundStyle(.secondary)
        }

        Section {
            LabeledContent("Accessibility") {
                HStack {
                    statusDot(status.accessibilityStatus == .granted)
                    Text(status.accessibilityStatusText)
                }
            }
            if status.accessibilityStatus != .granted {
                if let hint = status.accessibilityHint {
                    Text(hint)
                }
                HStack {
                    Spacer()
                    Button("Allow Accessibility…") { status.requestAccessibility() }
                }
            }
        } footer: {
            Text("Modifier-click and long press need Accessibility permission to intercept clicks in Finder.")
                .foregroundStyle(.secondary)
        }

        Section("Services") {
            Text("You can also open the popup from a folder's context menu with Services ▸ Dig into Folder with folderDig. You can assign a shortcut in System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Services.")
                .foregroundStyle(.secondary)
        }
    }

    /// A compact checkbox for one modifier key; the key's name is its tooltip.
    private func keyCheckbox(_ symbol: String, help: LocalizedStringKey, key: ModifierClickKeys) -> some View {
        Toggle(isOn: keyBinding(key)) {
            Text(verbatim: symbol)
        }
        .help(help)
    }

    /// Binds one checkbox to its bit of the stored key set.
    private func keyBinding(_ key: ModifierClickKeys) -> Binding<Bool> {
        Binding(
            get: { modifierClickKeys.contains(key) },
            set: { isOn in
                var keys = modifierClickKeys
                if isOn { keys.insert(key) } else { keys.remove(key) }
                modifierClickKeysRaw = keys.rawValue
            }
        )
    }

    @ViewBuilder
    private var updatesPane: some View {
        Section {
            LabeledContent("Current version", value: Self.versionNumberText)
            LabeledContent("Last checked") {
                if let date = updates.lastUpdateCheckDate {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Text("Never")
                }
            }
            HStack {
                Spacer()
                Button("Check for Updates…") { updates.checkForUpdates() }
                    .disabled(!updates.canCheckForUpdates)
            }
        }
        Section {
            Toggle("Check for updates automatically", isOn: Binding(
                get: { updates.automaticallyChecksForUpdates },
                set: { updates.setAutomaticallyChecksForUpdates($0) }
            ))
            Toggle("Download and install updates automatically", isOn: Binding(
                get: { updates.automaticallyDownloadsUpdates },
                set: { updates.setAutomaticallyDownloadsUpdates($0) }
            ))
            .disabled(!updates.automaticallyChecksForUpdates || !updates.allowsAutomaticUpdates)
        } footer: {
            Text("folderDig checks once a day. An update downloaded automatically is installed when folderDig quits, for example when you log out.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var aboutPane: some View {
        Section {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                Text(verbatim: "folderDig")
                    .font(.title)
                    .bold()
                Text(Self.versionText)
                    .foregroundStyle(.secondary)
                Text("Shows a folder's contents as a menu, right from Finder.")
                    .multilineTextAlignment(.center)
                if let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String {
                    Text(verbatim: copyright)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text("Updates are provided with Sparkle.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    /// "0.1.0 (1)" from the bundle's version keys.
    private static var versionNumberText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "-"
        let build = info?["CFBundleVersion"] as? String ?? "-"
        return "\(version) (\(build))"
    }

    /// "Version 0.1.0 (1)".
    private static var versionText: String {
        String(localized: "Version \(versionNumberText)")
    }

    private func statusDot(_ isOK: Bool) -> some View {
        Circle()
            .fill(isOK ? Color.green : Color.orange)
            .frame(width: 8, height: 8)
    }
}
