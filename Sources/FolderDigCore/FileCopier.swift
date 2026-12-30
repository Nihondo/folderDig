// MARK: - FileCopier.swift
// Copies a file or folder into another folder, for "Paste Here". Never replaces anything: when the
// name is taken, the copy gets another one. The copy is made in a temporary folder on the same volume
// and then moved into place, so a failed copy leaves nothing behind in the destination.
// Items can be protected from being moved or deleted: locked, without write permission, or with an
// access control list that denies it, as ~/Documents has. The copy has all of these too.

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
        // A link to a folder can be on another volume than the folder.
        let folder = URL(fileURLWithPath: try realPath(folder), isDirectory: true)
        let isFolder = isDirectory(source.path)
        if isFolder, contains(try realPath(source), folder.path) {
            throw FileCopierError.intoItself
        }

        let temporaryFolder = try makeTemporaryFolder(for: folder)
        defer { removeTemporaryFolder(temporaryFolder) }
        let copy = temporaryFolder.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: copy)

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

    // MARK: Temporary folder

    /// A new folder on the volume of `folder`: the system's, or else a hidden one in `folder` itself.
    private static func makeTemporaryFolder(for folder: URL) throws -> URL {
        let manager = FileManager.default
        if let temporaryFolder = try? manager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true
        ) {
            if let volume = device(of: folder.path), device(of: temporaryFolder.path) == volume {
                return temporaryFolder
            }
            try? manager.removeItem(at: temporaryFolder)
        }
        let hidden = folder.appendingPathComponent(".folderDig-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: hidden, withIntermediateDirectories: false)
        return hidden
    }

    /// After a failure the folder still holds the copy, and protected items in it cannot be deleted.
    static func removeTemporaryFolder(_ folder: URL) {
        let manager = FileManager.default
        if (try? manager.removeItem(at: folder)) != nil { return }
        _ = Protection(liftedFrom: folder.path)
        let items = manager.enumerator(at: folder, includingPropertiesForKeys: nil, errorHandler: { _, _ in true })
        // A folder is unprotected before the enumerator goes into it.
        while let item = items?.nextObject() as? URL {
            _ = Protection(liftedFrom: item.path)
        }
        try? manager.removeItem(at: folder)
    }

    private static func device(of path: String) -> dev_t? {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_dev : nil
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

    /// Lifts the protection of the copy for the move and then sets it again.
    private static func withMovable(_ copy: URL, move: () throws -> URL) throws -> URL {
        let protection = Protection(liftedFrom: copy.path)
        let destination = try move()
        protection.restore(to: destination.path)
        return destination
    }

    /// What kept an item from being moved or deleted. Symbolic links are not followed.
    private final class Protection {
        private static let lockFlags = UInt32(UF_IMMUTABLE | UF_APPEND)

        private var flags: UInt32?
        private var mode: mode_t?
        private var accessList: acl_t?

        init(liftedFrom path: String) {
            var info = stat()
            guard lstat(path, &info) == 0 else { return }
            if info.st_flags & Self.lockFlags != 0 {
                flags = info.st_flags
                lchflags(path, info.st_flags & ~Self.lockFlags)
            }
            if let list = acl_get_link_np(path, ACL_TYPE_EXTENDED) {
                accessList = list
                if let empty = acl_init(1) {
                    acl_set_link_np(path, ACL_TYPE_EXTENDED, empty)
                    acl_free(UnsafeMutableRawPointer(empty))
                }
            }
            if info.st_mode & S_IFMT == S_IFDIR, info.st_mode & S_IRWXU != S_IRWXU {
                mode = info.st_mode & 0o7777
                chmod(path, (info.st_mode & 0o7777) | S_IRWXU)
            }
        }

        func restore(to path: String) {
            if let mode { chmod(path, mode) }
            if let accessList { acl_set_link_np(path, ACL_TYPE_EXTENDED, accessList) }
            if let flags { lchflags(path, flags) }
        }

        deinit {
            if let accessList { acl_free(UnsafeMutableRawPointer(accessList)) }
        }
    }

    // MARK: Paths

    /// `false` for a symbolic link: the link itself is copied.
    private static func isDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    /// Compares bytes: a "/" followed by a combining mark is not equal to the character "/".
    private static func contains(_ outer: String, _ inner: String) -> Bool {
        let outer = outer == "/" ? "" : outer
        return (inner + "/").utf8.starts(with: (outer + "/").utf8)
    }

    private static func realPath(_ url: URL) throws -> String {
        guard let resolved = realpath(url.path, nil) else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
