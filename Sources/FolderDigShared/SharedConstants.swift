// MARK: - SharedConstants.swift
// Identifiers shared by the app (agent and interactive modes) and the launchd plist.

import Foundation

public enum SharedConstants {
    /// Bundle identifier of the main app.
    public static let appBundleIdentifier = "com.dmng.folderDig"

    /// Label of the launchd agent (`Contents/Library/LaunchAgents/<label>.plist`).
    public static let agentLabel = "com.dmng.folderDig.agent"

    /// File name passed to `SMAppService.agent(plistName:)`.
    public static let agentPlistName = "com.dmng.folderDig.agent.plist"

    /// Environment variable set by the launchd plist. Its presence selects agent mode.
    public static let launchedByLaunchdEnvironmentKey = "FOLDERDIG_LAUNCHED_BY_LAUNCHD"

    /// Logging subsystem for `os.Logger`.
    public static let logSubsystem = "com.dmng.folderDig"
}
