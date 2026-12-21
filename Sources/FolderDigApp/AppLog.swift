// MARK: - AppLog.swift
// os.Logger instances. View with:
//   log stream --predicate 'subsystem == "com.dmng.folderDig"' --level debug

import os

enum AppLog {
    static let lifecycle = Logger(subsystem: SharedConstants.logSubsystem, category: "lifecycle")
    static let popup = Logger(subsystem: SharedConstants.logSubsystem, category: "popup")
}
