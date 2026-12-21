// MARK: - FolderLinkResolver.swift
// Resolves Finder aliases and symbolic links that point to folders.
// Used by modifier-click (the clicked item), the Services entry and the popup menu (link entries
// become submenus; loading is lazy, so a link cycle goes only as deep as the user browses).

import Foundation
import UniformTypeIdentifiers

enum FolderLinkResolver {
    /// The folder `url` stands for: the item itself when it is a folder (symbolic links are followed),
    /// or the target of a Finder alias that points to a folder. Never mounts a volume or shows UI.
    static func folder(for url: URL) -> URL? {
        if isFolder(url.path) { return url }
        guard (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true,
              let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]),
              isFolder(target.path)
        else { return nil }
        return target
    }

    /// The folder a listed alias or symbolic link points to, or `nil` for any other entry.
    /// Entries that are not links are rejected by their type alone, without touching the disk.
    static func linkedFolder(of entry: DirectoryEntry) -> URL? {
        guard !entry.isFolder, isLinkType(entry.typeIdentifier) else { return nil }
        return folder(for: URL(fileURLWithPath: entry.path))
    }

    /// `true` for directories that are not packages (bundles such as `.app` count as files).
    /// Symbolic links are followed.
    static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard path.hasPrefix("/"),
              FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else { return false }
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isPackageKey])
        return values?.isPackage != true
    }

    private static func isLinkType(_ identifier: String?) -> Bool {
        guard let type = identifier.flatMap(UTType.init) else { return false }
        return type.conforms(to: .aliasFile) || type.conforms(to: .symbolicLink)
    }
}
