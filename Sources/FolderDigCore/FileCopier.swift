// MARK: - FileCopier.swift
// Copies a file or folder into another folder, for "Paste Here". Never replaces anything: when the
// name is taken, the copy gets another one. The copy is made in a temporary folder on the same volume
// and then moved into place, so a failed copy leaves nothing behind in the destination.

import Darwin
import Foundation

enum FileCopierError: Error {
    /// The destination is the folder to be copied, or lies inside it.
    case intoItself
}

enum FileCopier {
    /// The name for a copy of a base name (without its extension); the number is 1 for the first copy.
    typealias CopyNaming = @Sendable (_ baseName: String, _ number: Int) -> String

    /// Returns the URL of the new copy.
    @discardableResult
    static func copy(_ source: URL, into folder: URL, naming: CopyNaming) throws -> URL {
        let isFolder = isDirectory(source.path)
        if isFolder, try contains(source, folder) {
            throw FileCopierError.intoItself
        }

        let manager = FileManager.default
        let temporaryFolder = try manager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true
        )
        defer { try? manager.removeItem(at: temporaryFolder) }
        let copy = temporaryFolder.appendingPathComponent(source.lastPathComponent)
        try manager.copyItem(at: source, to: copy)

        // The dot in the name of a plain folder does not start an extension; in a package's it does.
        let isPlainFolder = isFolder
            && (try? source.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
        return try withMovable(copy) {
            var number = 0
            while true {
                let name = name(for: source.lastPathComponent, isPlainFolder: isPlainFolder, number: number, naming: naming)
                let destination = folder.appendingPathComponent(name)
                if try moveWithoutReplacing(copy, to: destination) {
                    return destination
                }
                number += 1
            }
        }
    }

    /// The original name for number 0, else the name of that copy with the extension kept at the end.
    static func name(for original: String, isPlainFolder: Bool, number: Int, naming: CopyNaming) -> String {
        guard number > 0 else { return original }
        let fileExtension = isPlainFolder ? "" : (original as NSString).pathExtension
        guard !fileExtension.isEmpty else { return naming(original, number) }
        return naming((original as NSString).deletingPathExtension, number) + "." + fileExtension
    }

    // MARK: Moving into place

    /// Returns `false` if the name is taken. The check and the move are one step where the file system
    /// supports it.
    private static func moveWithoutReplacing(_ item: URL, to destination: URL) throws -> Bool {
        if renamex_np(item.path, destination.path, UInt32(RENAME_EXCL)) == 0 { return true }
        switch errno {
        case EEXIST:
            return false
        case ENOTSUP, EINVAL:
            var info = stat()
            guard lstat(destination.path, &info) != 0 else { return false }
            try FileManager.default.moveItem(at: item, to: destination)
            return true
        default:
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    /// A locked item, or a folder without write permission, cannot be moved to another folder. The copy
    /// has these from the original, so lift them for the move and then set them again.
    private static func withMovable(_ copy: URL, move: () throws -> URL) throws -> URL {
        var info = stat()
        guard lstat(copy.path, &info) == 0 else { return try move() }
        let isLocked = info.st_flags & UInt32(UF_IMMUTABLE) != 0
        let isReadOnlyFolder = info.st_mode & S_IFMT == S_IFDIR && info.st_mode & S_IWUSR == 0
        if isLocked { lchflags(copy.path, info.st_flags & ~UInt32(UF_IMMUTABLE)) }
        if isReadOnlyFolder { chmod(copy.path, (info.st_mode & 0o7777) | S_IWUSR) }
        let destination = try move()
        if isReadOnlyFolder { chmod(destination.path, info.st_mode & 0o7777) }
        if isLocked { lchflags(destination.path, info.st_flags) }
        return destination
    }

    // MARK: Paths

    /// `false` for a symbolic link: the link itself is copied.
    private static func isDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    private static func contains(_ outer: URL, _ inner: URL) throws -> Bool {
        let outerPath = try realPath(outer), innerPath = try realPath(inner)
        return innerPath == outerPath || innerPath.hasPrefix(outerPath == "/" ? "/" : outerPath + "/")
    }

    private static func realPath(_ url: URL) throws -> String {
        guard let resolved = realpath(url.path, nil) else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
