// MARK: - DirectoryScanner.swift
// Lists one folder for the popup menu: filtered and sorted, through the listing cache.

import Darwin
import Foundation

public struct DirectoryScanner: Sendable {
    public let cache: DirectoryListingCache

    public init(cache: DirectoryListingCache = DirectoryListingCache()) {
        self.cache = cache
    }

    /// Children of `url`, filtered and sorted for display. Throws when the folder is unreadable.
    public func listEntries(of url: URL, options: ScanOptions) throws -> [DirectoryEntry] {
        var entries = try cache.listing(of: url)
        if options.sortOrder == .dateModified {
            for index in entries.indices {
                entries[index].modificationDate = Self.modificationDate(ofPath: entries[index].path)
            }
        }
        return Self.arrange(entries, options: options)
    }

    /// Drops hidden entries and sorts the rest as the options ask.
    static func arrange(_ entries: [DirectoryEntry], options: ScanOptions) -> [DirectoryEntry] {
        let visible = options.showsHiddenFiles ? entries : entries.filter { !$0.isHidden }
        return visible.sorted { lhs, rhs in
            if options.foldersFirst, lhs.isFolder != rhs.isFolder {
                return lhs.isFolder
            }
            // Items without a date come last; equal dates fall back to the name.
            let lhsDate = sortDate(of: lhs, order: options.sortOrder) ?? .distantPast
            let rhsDate = sortDate(of: rhs, order: options.sortOrder) ?? .distantPast
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// The date `order` sorts by, which the popup can also show; `nil` when sorting by name.
    static func sortDate(of entry: DirectoryEntry, order: ListingSortOrder) -> Date? {
        switch order {
        case .name: nil
        case .dateModified: entry.modificationDate
        case .dateAdded: entry.addedDate
        }
    }

    /// The modification date of the item itself; a symbolic link is not followed.
    private static func modificationDate(ofPath path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let time = info.st_mtimespec
        return Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000)
    }

    static func displayName(of url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.localizedNameKey])
        return values?.localizedName ?? url.lastPathComponent
    }
}
