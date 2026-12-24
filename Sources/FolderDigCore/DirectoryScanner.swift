// MARK: - DirectoryScanner.swift
// Lists one folder for the popup menu: filtered and sorted, through the listing cache.

import Foundation

public struct DirectoryScanner: Sendable {
    public let cache: DirectoryListingCache

    public init(cache: DirectoryListingCache = DirectoryListingCache()) {
        self.cache = cache
    }

    /// Children of `url`, filtered and sorted for display. Throws when the folder is unreadable.
    public func listEntries(of url: URL, options: ScanOptions) throws -> [DirectoryEntry] {
        Self.arrange(try cache.listing(of: url), options: options)
    }

    /// Drops hidden entries and sorts the rest as the options ask.
    static func arrange(_ entries: [DirectoryEntry], options: ScanOptions) -> [DirectoryEntry] {
        let visible = options.showsHiddenFiles ? entries : entries.filter { !$0.isHidden }
        return visible.sorted { lhs, rhs in
            if options.foldersFirst, lhs.isFolder != rhs.isFolder {
                return lhs.isFolder
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func displayName(of url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.localizedNameKey])
        return values?.localizedName ?? url.lastPathComponent
    }
}
