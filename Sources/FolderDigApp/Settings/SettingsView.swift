// MARK: - SettingsView.swift
// Settings window content: a sidebar of panes (status, ways to open the popup, popup menu contents).

import ServiceManagement
import SwiftUI

@MainActor
@Observable
final class SettingsStatusModel {
    private(set) var agentStatus: SMAppService.Status = .notRegistered
    private(set) var isAccessibilityGranted = false
    private(set) var lastError: String?

    func refresh() {
        agentStatus = AgentRegistration.status
        isAccessibilityGranted = AccessibilityPermission.isGranted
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
}

/// A page of the settings window, listed in the sidebar.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case opening
    case popupMenu

    /// The pane itself, so that `List(selection:)` binds to `SettingsPane?`.
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .opening: "Opening"
        case .popupMenu: "Popup Menu"
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .opening: "cursorarrow.click"
        case .popupMenu: "filemenu.and.selection"
        }
    }
}

struct SettingsView: View {
    @State var status: SettingsStatusModel

    @AppStorage("settingsPane") private var selectedPane = SettingsPane.general
    @AppStorage(AppSettings.Key.popupMaxItemsPerFolder) private var popupMaxItems = AppSettings.Default
        .popupMaxItemsPerFolder
    @AppStorage(AppSettings.Key.showsHiddenFiles) private var showsHiddenFiles = AppSettings.Default.showsHiddenFiles
    @AppStorage(AppSettings.Key.foldersFirst) private var foldersFirst = AppSettings.Default.foldersFirst
    @AppStorage(AppSettings.Key.showsIcons) private var showsIcons = AppSettings.Default.showsIcons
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
        }
        Section("Listing") {
            Toggle("Show hidden files", isOn: $showsHiddenFiles)
            Toggle("Show folders first", isOn: $foldersFirst)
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
                Text("Hold the keys and right-click a folder (or a window's background) in Finder to show its contents instead of Finder's menu.")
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
            Text("Hold the left button on a folder (or a window's background) in Finder to show its contents. Releasing sooner, or moving the pointer, clicks or drags as usual. Avoid pausing before a drag.")
                .foregroundStyle(.secondary)
        }

        Section {
            LabeledContent("Accessibility") {
                HStack {
                    statusDot(status.isAccessibilityGranted)
                    Text(status.isAccessibilityGranted ? "Allowed" : "Not allowed")
                }
            }
            if !status.isAccessibilityGranted {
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

    private func statusDot(_ isOK: Bool) -> some View {
        Circle()
            .fill(isOK ? Color.green : Color.orange)
            .frame(width: 8, height: 8)
    }
}
