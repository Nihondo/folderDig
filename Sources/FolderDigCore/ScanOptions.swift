// MARK: - ScanOptions.swift
// Presentation options for listing a folder.

import Foundation

public struct ScanOptions: Sendable, Equatable {
    public var showsHiddenFiles: Bool
    public var foldersFirst: Bool

    public init(showsHiddenFiles: Bool = false, foldersFirst: Bool = true) {
        self.showsHiddenFiles = showsHiddenFiles
        self.foldersFirst = foldersFirst
    }
}
