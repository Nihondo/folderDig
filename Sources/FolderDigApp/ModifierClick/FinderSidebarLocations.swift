// MARK: - FinderSidebarLocations.swift
// Maps the name shown on a Finder sidebar row to a folder. The sidebar's accessibility elements
// carry only the display name, no URL (verified on macOS 27.2), so the name is looked up among the
// sidebar's own lists (Favorites and Locations, read through the deprecated LSSharedFileList API,
// which still works and needs no Full Disk Access), iCloud Drive and the mounted volumes.

import Foundation

enum FinderSidebarLocations {
    struct Location {
        let name: String
        let url: URL
    }

    /// The folder for the `occurrence`-th sidebar row (0-based, counted from the top) named `name`,
    /// or `nil` when no sidebar location has that name (Recents, AirDrop, tags, devices, headers).
    static func folder(named name: String, occurrence: Int) -> URL? {
        location(named: name, occurrence: occurrence, in: locations())
            .flatMap { FolderLinkResolver.container(for: $0.url) }
    }

    /// `nil` when there are fewer locations with that name: the row is something else, such as a tag.
    static func location(named name: String, occurrence: Int, in locations: [Location]) -> Location? {
        let key = comparableName(name)
        let matches = locations.filter { comparableName($0.name) == key }
        return matches.indices.contains(occurrence) ? matches[occurrence] : nil
    }

    /// The sidebar writes some names differently from the file system: "iCloud Drive" has a
    /// no-break space (U+00A0, verified on macOS 27.2). Whitespace becomes a plain space,
    /// direction marks and isolates are dropped, and both sides are compared in NFC.
    static func comparableName(_ name: String) -> String {
        let directionMarks: Set<Unicode.Scalar> = ["\u{200E}", "\u{200F}", "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}"]
        var scalars = String.UnicodeScalarView()
        for scalar in name.unicodeScalars where !directionMarks.contains(scalar) {
            scalars.append(CharacterSet.whitespaces.contains(scalar) ? " " : scalar)
        }
        return String(scalars).precomposedStringWithCanonicalMapping
    }

    /// Candidates in sidebar order (Favorites, then Locations), so that the n-th row with a name
    /// matches the n-th candidate with it. A folder that is in both sections has two rows, so it is
    /// listed twice.
    static func locations() -> [Location] {
        let reader: SharedFileListReading = SharedFileListReader()
        var result = reader.items(in: .favoriteItems)
        var paths: Set<String> = []
        func appendIfNew(_ location: Location) {
            guard paths.insert(location.url.standardizedFileURL.path).inserted else { return }
            result.append(location)
        }
        if let iCloudDrive = iCloudDriveLocation() {
            appendIfNew(iCloudDrive)
        }
        reader.items(in: .favoriteVolumes).forEach(appendIfNew)
        // The Locations list omits some mounted volumes, such as external disks.
        mountedVolumes().forEach(appendIfNew)
        return result
    }

    private static func iCloudDriveLocation() -> Location? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard let name = try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName else { return nil }
        return Location(name: name, url: url)
    }

    private static func mountedVolumes() -> [Location] {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeLocalizedNameKey],
            options: [.skipHiddenVolumes]
        ) ?? []
        return urls.compactMap { url in
            guard let name = try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName
            else { return nil }
            return Location(name: name, url: url)
        }
    }
}

// MARK: - LSSharedFileList

enum SharedFileList {
    case favoriteItems
    case favoriteVolumes
}

/// Reached only through this protocol, so the deprecated calls inside the deprecated conformance
/// do not warn at the call site.
private protocol SharedFileListReading {
    func items(in list: SharedFileList) -> [FinderSidebarLocations.Location]
}

private struct SharedFileListReader: SharedFileListReading {
    @available(macOS, deprecated: 10.11, message: "No replacement exposes the Finder sidebar lists.")
    func items(in list: SharedFileList) -> [FinderSidebarLocations.Location] {
        // The values of kLSSharedFileListFavoriteItems / kLSSharedFileListFavoriteVolumes, which
        // Swift 6 rejects as shared mutable state.
        let listType = switch list {
        case .favoriteItems: "com.apple.LSSharedFileList.FavoriteItems"
        case .favoriteVolumes: "com.apple.LSSharedFileList.FavoriteVolumes"
        }
        guard let sharedList = LSSharedFileListCreate(nil, listType as CFString, nil)?.takeRetainedValue() else { return [] }
        var seed: UInt32 = 0
        guard let snapshot = LSSharedFileListCopySnapshot(sharedList, &seed)?.takeRetainedValue() as? [LSSharedFileListItem]
        else { return [] }
        let flags = LSSharedFileListResolutionFlags(kLSSharedFileListNoUserInteraction | kLSSharedFileListDoNotMountVolumes)
        return snapshot.compactMap { item in
            guard let url = LSSharedFileListItemCopyResolvedURL(item, flags, nil)?.takeRetainedValue() as URL?,
                  url.isFileURL
            else { return nil }
            let name = LSSharedFileListItemCopyDisplayName(item).takeRetainedValue() as String
            return FinderSidebarLocations.Location(name: name, url: url)
        }
    }
}
