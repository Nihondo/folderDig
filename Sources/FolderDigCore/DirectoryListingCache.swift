// MARK: - DirectoryListingCache.swift
// Per-directory listing cache validated by the directory's modification time.

import Darwin
import Foundation

/// One child of a directory as read from the file system (unfiltered, unsorted).
public struct DirectoryEntry: Sendable, Equatable {
    public var name: String
    public var path: String
    /// `true` for real folders only. Packages, symbolic links and aliases are `false`; the popup
    /// resolves links to folders itself (`FolderLinkResolver.linkedContainer(of:)`).
    public var isFolder: Bool
    public var isHidden: Bool
    public var typeIdentifier: String?
    /// Not filled by the cache: changing a file's contents does not change its folder's
    /// modification time, so a cached date could be out of date.
    public var modificationDate: Date?
    /// When the item was put into its folder.
    public var addedDate: Date?

    public init(
        name: String,
        path: String,
        isFolder: Bool,
        isHidden: Bool,
        typeIdentifier: String?,
        modificationDate: Date? = nil,
        addedDate: Date? = nil
    ) {
        self.name = name
        self.path = path
        self.isFolder = isFolder
        self.isHidden = isHidden
        self.typeIdentifier = typeIdentifier
        self.modificationDate = modificationDate
        self.addedDate = addedDate
    }
}

/// Thread-safe LRU cache of directory listings used by the popup menu.
public final class DirectoryListingCache: @unchecked Sendable {
    public typealias Loader = @Sendable (URL) throws -> [DirectoryEntry]

    private struct Stamp: Equatable {
        var seconds: Int
        var nanoseconds: Int
    }

    private struct Record {
        var stamp: Stamp
        var entries: [DirectoryEntry]
        var lastAccess: UInt64
    }

    private let capacity: Int
    private let loader: Loader
    private let lock = NSLock()
    private var records: [String: Record] = [:]
    private var accessCounter: UInt64 = 0
    private var loads = 0

    public init(capacity: Int = 500, loader: @escaping Loader = DirectoryListingCache.readEntries) {
        self.capacity = max(1, capacity)
        self.loader = loader
    }

    public var count: Int {
        lock.withLock { records.count }
    }

    /// Number of times the loader hit the disk (for tests and diagnostics).
    public var loadCount: Int {
        lock.withLock { loads }
    }

    /// Returns the listing of `url`, reading the disk only when the directory changed. A symbolic link
    /// is resolved first, so that a link that now points elsewhere never gives the entries of its old
    /// target; the entries have their paths in the target.
    public func listing(of url: URL) throws -> [DirectoryEntry] {
        let path = Self.followingLink(url.standardizedFileURL).path
        let stamp = try Self.modificationStamp(ofPath: path)

        if let cached = lock.withLock({ () -> [DirectoryEntry]? in
            guard var record = records[path], record.stamp == stamp else { return nil }
            accessCounter += 1
            record.lastAccess = accessCounter
            records[path] = record
            return record.entries
        }) {
            return cached
        }

        let entries = try loader(URL(fileURLWithPath: path, isDirectory: true))
        lock.withLock {
            accessCounter += 1
            loads += 1
            records[path] = Record(stamp: stamp, entries: entries, lastAccess: accessCounter)
            evictIfNeeded()
        }
        return entries
    }

    public func removeAll() {
        lock.withLock { records.removeAll() }
    }

    private func evictIfNeeded() {
        let overflow = records.count - capacity
        guard overflow > 0 else { return }
        let oldest = records
            .sorted { $0.value.lastAccess < $1.value.lastAccess }
            .prefix(overflow)
            .map(\.key)
        for key in oldest {
            records.removeValue(forKey: key)
        }
    }

    private static func modificationStamp(ofPath path: String) throws -> Stamp {
        var info = stat()
        guard stat(path, &info) == 0 else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: path])
        }
        return Stamp(seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
    }

    private static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey, .localizedNameKey, .contentTypeKey,
        .addedToDirectoryDateKey,
    ]

    /// Default loader: reads the directory with `FileManager`, which does not follow a symbolic link.
    @Sendable public static func readEntries(of url: URL) throws -> [DirectoryEntry] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: resourceKeys,
            options: []
        )
        return urls.map { childURL in
            let values = try? childURL.resourceValues(forKeys: Set(resourceKeys))
            let isDirectory = values?.isDirectory ?? false
            let isPackage = values?.isPackage ?? false
            let isSymbolicLink = values?.isSymbolicLink ?? false
            let isFolder = isDirectory && !isPackage && !isSymbolicLink
            let fileName = childURL.lastPathComponent
            // Folders and packages use Finder's localized name; plain files keep their extension.
            let name = (isDirectory ? values?.localizedName : nil) ?? fileName
            return DirectoryEntry(
                name: name,
                path: childURL.path,
                isFolder: isFolder,
                isHidden: values?.isHidden ?? fileName.hasPrefix("."),
                typeIdentifier: values?.contentType?.identifier,
                addedDate: values?.addedToDirectoryDate
            )
        }
    }

    /// The folder `url` points to if it is a symbolic link.
    /// `URL.resolvingSymlinksInPath()` cannot be used: it turns `/private/tmp` back into the link `/tmp`.
    private static func followingLink(_ url: URL) -> URL {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK,
              let resolved = realpath(url.path, nil)
        else { return url }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }
}
