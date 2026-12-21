// MARK: - AgentRegistration.swift
// Registers the bundled launchd agent (Contents/Library/LaunchAgents) with SMAppService.

import ServiceManagement

@MainActor
enum AgentRegistration {
    static var service: SMAppService {
        SMAppService.agent(plistName: SharedConstants.agentPlistName)
    }

    static var status: SMAppService.Status {
        service.status
    }

    /// Registers the agent unless it is already registered (enabled or waiting for approval).
    static func registerIfNeeded() throws {
        switch service.status {
        case .enabled, .requiresApproval:
            return
        case .notRegistered, .notFound:
            try service.register()
        @unknown default:
            try service.register()
        }
    }

    /// Unregisters and registers again, e.g. after the app was moved.
    static func reregister() async throws {
        try? await service.unregister()
        try service.register()
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
