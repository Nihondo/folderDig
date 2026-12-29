// MARK: - FolderLinkResolver.swift
// Decides which items the popup can show the contents of (folders and ZIP archives), and resolves
// Finder aliases and symbolic links that point to one.
// Used by modifier-click (the clicked item), the Services entry and the popup menu (link entries
// become submenus; loading is lazy, so a link cycle goes only as deep as the user browses).

import Foundation
import UniformTypeIdentifiers

enum FolderLinkResolver {
    /// The folder or ZIP archive `url` stands for: the item itself (symbolic links are followed), or
    /// the target of a Finder alias that points to one. Never mounts a volume or shows UI.
    static func container(for url: URL) -> URL? {
        if isContainer(url) { return url }
        guard (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true,
              let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]),
              isContainer(target)
        else { return nil }
        return target
    }

    static func isContainer(_ url: URL) -> Bool {
        isFolder(url.path) || isZipArchive(url)
    }

    /// Symbolic links are followed. Formats based on ZIP count only if their type says so, such as
    /// `.jar`; Office documents and e-books do not.
    static func isZipArchive(_ url: URL) -> Bool {
        let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey])
        return values?.isRegularFile == true && values?.contentType?.conforms(to: .zip) == true
    }

    /// Decides by the listed type alone, without touching the disk.
    static func isZipArchive(_ entry: DirectoryEntry) -> Bool {
        !entry.isFolder && entry.typeIdentifier.flatMap(UTType.init)?.conforms(to: .zip) == true
    }

    /// The folder or ZIP archive a listed alias or symbolic link points to, or `nil` for any other entry.
    /// Entries that are not links are rejected by their type alone, without touching the disk.
    static func linkedContainer(of entry: DirectoryEntry) -> URL? {
        guard !entry.isFolder, isLinkType(entry.typeIdentifier) else { return nil }
        return container(for: URL(fileURLWithPath: entry.path))
    }

    /// `true` for directories that are not packages (bundles such as `.app` count as files).
    /// Symbolic links are followed.
    static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard path.hasPrefix("/"),
              FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else { return false }
        // The values of a symbolic link describe the link itself, which is never a package.
        let values = try? URL(fileURLWithPath: path).resolvingSymlinksInPath().resourceValues(forKeys: [.isPackageKey])
        return values?.isPackage != true
    }

    private static func isLinkType(_ identifier: String?) -> Bool {
        guard let type = identifier.flatMap(UTType.init) else { return false }
        return type.conforms(to: .aliasFile) || type.conforms(to: .symbolicLink)
    }
}
