// MARK: - ScanOptions.swift
// Presentation options for listing a folder.

import Foundation

/// How the items of a folder are ordered. Dates sort from newest to oldest.
public enum ListingSortOrder: String, CaseIterable, Sendable {
    case name
    case dateModified
    case dateAdded
}

public struct ScanOptions: Sendable, Equatable {
    public var showsHiddenFiles: Bool
    public var foldersFirst: Bool
    public var sortOrder: ListingSortOrder

    public init(showsHiddenFiles: Bool = false, foldersFirst: Bool = true, sortOrder: ListingSortOrder = .name) {
        self.showsHiddenFiles = showsHiddenFiles
        self.foldersFirst = foldersFirst
        self.sortOrder = sortOrder
    }
}
