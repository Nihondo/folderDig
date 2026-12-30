// MARK: - FileCopierTests.swift

import Darwin
import XCTest

final class FileCopierTests: XCTestCase {
    private var tree: TemporaryTree!

    override func setUpWithError() throws {
        tree = try TemporaryTree()
    }

    private static let naming: FileCopier.CopyNaming = { $1 == 1 ? "\($0) copy" : "\($0) copy \($1)" }

    private func paste(_ source: URL, into folder: URL) throws -> String {
        try FileCopier.copy(source, into: folder, naming: Self.naming).lastPathComponent
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    func testNamesOfCopies() {
        func name(_ original: String, _ number: Int, isPlainFolder: Bool = false) -> String {
            FileCopier.name(for: original, isPlainFolder: isPlainFolder, number: number, naming: Self.naming)
        }
        XCTAssertEqual(name("photo.png", 0), "photo.png")
        XCTAssertEqual(name("photo.png", 1), "photo copy.png")
        XCTAssertEqual(name("photo.png", 2), "photo copy 2.png")
        XCTAssertEqual(name("README", 1), "README copy")
        XCTAssertEqual(name(".zshrc", 1), ".zshrc copy")
        XCTAssertEqual(name("App 1.2", 1, isPlainFolder: true), "App 1.2 copy")
    }

    func testCopiesWithoutReplacing() throws {
        let source = try tree.file("source/file.txt")
        try Data("new".utf8).write(to: source)
        let folder = try tree.folder("target")
        let existing = try tree.file("target/file.txt")
        try Data("old".utf8).write(to: existing)

        XCTAssertEqual(try paste(source, into: folder), "file copy.txt")
        XCTAssertEqual(try paste(source, into: folder), "file copy 2.txt")

        XCTAssertEqual(try names(in: folder), ["file copy 2.txt", "file copy.txt", "file.txt"])
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "old")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("file copy.txt"), encoding: .utf8), "new")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "new")
    }

    func testNameOfBrokenLinkIsTaken() throws {
        let source = try tree.file("source/file.txt")
        let folder = try tree.folder("target")
        try FileManager.default.createSymbolicLink(
            atPath: folder.appendingPathComponent("file.txt").path, withDestinationPath: "/missing"
        )

        XCTAssertEqual(try paste(source, into: folder), "file copy.txt")
    }

    func testCopiesFolderWithContents() throws {
        try tree.file("source/sub/file.txt")
        let folder = try tree.folder("target")

        XCTAssertEqual(try paste(tree.root.appendingPathComponent("source"), into: folder), "source")
        XCTAssertEqual(try names(in: folder.appendingPathComponent("source/sub")), ["file.txt"])
    }

    func testFolderCanBeDuplicatedInItsOwnParent() throws {
        let source = try tree.folder("target/folder")

        XCTAssertEqual(try paste(source, into: tree.root.appendingPathComponent("target")), "folder copy")
    }

    func testFolderIsNotCopiedIntoItself() throws {
        let source = try tree.folder("source")
        let inner = try tree.folder("source/inner")
        // A "/" and a combining mark are one character in Swift.
        let combining = try tree.folder("source/inner/\u{301}sub")
        // A sibling whose name starts the same is not inside it.
        let sibling = try tree.folder("source 2")
        let link = tree.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: inner)

        for folder in [source, inner, link, combining] {
            XCTAssertThrowsError(try paste(source, into: folder)) { XCTAssertTrue($0 is FileCopierError) }
        }
        XCTAssertEqual(try names(in: source), ["inner"])
        XCTAssertEqual(try names(in: inner), ["\u{301}sub"])
        XCTAssertEqual(try names(in: combining), [])
        XCTAssertEqual(try paste(source, into: sibling), "source")
    }

    func testSymbolicLinkIsCopiedAsLink() throws {
        try tree.folder("source")
        let link = tree.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "source")
        let folder = try tree.folder("source/target")

        XCTAssertEqual(try paste(link, into: folder), "link")
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("link").path), "source"
        )
    }

    func testLockedFileAndReadOnlyFolderKeepTheirState() throws {
        let file = try tree.file("locked.txt")
        let readOnly = try tree.folder("read only")
        let folder = try tree.folder("target")
        chmod(readOnly.path, 0o555)
        chflags(file.path, UInt32(UF_IMMUTABLE))
        defer {
            for path in [file.path, folder.appendingPathComponent("locked.txt").path] { chflags(path, 0) }
            for path in [readOnly.path, folder.appendingPathComponent("read only").path] { chmod(path, 0o755) }
        }

        XCTAssertEqual(try paste(file, into: folder), "locked.txt")
        XCTAssertEqual(try paste(readOnly, into: folder), "read only")

        var info = stat()
        XCTAssertEqual(lstat(folder.appendingPathComponent("locked.txt").path, &info), 0)
        XCTAssertNotEqual(info.st_flags & UInt32(UF_IMMUTABLE), 0)
        XCTAssertEqual(lstat(folder.appendingPathComponent("read only").path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o555)
    }

    func testCopiesIntoTheTargetOfALink() throws {
        let folder = try tree.folder("target")
        let link = tree.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)

        let copy = try FileCopier.copy(try tree.file("file.txt"), into: link, naming: Self.naming)

        XCTAssertEqual(copy.deletingLastPathComponent().lastPathComponent, "target")
        XCTAssertEqual(try names(in: folder), ["file.txt"])
    }

    /// ~/Documents and the other folders of a home folder have such an access control list.
    func testFolderThatDeniesDeletionIsCopiedWithItsAccessList() throws {
        let source = try tree.folder("source")
        let folder = try tree.folder("target")
        try chmodTool("+a", "everyone deny delete", source)
        let copy = folder.appendingPathComponent("source")
        defer { for url in [source, copy] { try? chmodTool("-N", url) } }

        XCTAssertEqual(try paste(source, into: folder), "source")
        let list = try XCTUnwrap(acl_get_link_np(copy.path, ACL_TYPE_EXTENDED))
        acl_free(UnsafeMutableRawPointer(list))
    }

    /// What is left after a failed copy of a folder with such items.
    func testTemporaryFolderWithProtectedItemsIsRemoved() throws {
        let folder = try tree.folder("temporary")
        let locked = try tree.file("temporary/copy/locked.txt")
        let readOnly = try tree.file("temporary/copy/read only/sub/file.txt").deletingLastPathComponent()
        let denied = try tree.file("temporary/copy/denied/file.txt").deletingLastPathComponent()
        let outside = try tree.file("outside.txt")
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("copy/link"), withDestinationURL: outside
        )
        chflags(outside.path, UInt32(UF_IMMUTABLE))
        defer { chflags(outside.path, 0) }
        chflags(locked.path, UInt32(UF_IMMUTABLE))
        chmod(readOnly.path, 0o555)
        chmod(readOnly.deletingLastPathComponent().path, 0o555)
        try chmodTool("+a", "everyone deny delete,delete_child", denied)
        XCTAssertThrowsError(try FileManager.default.removeItem(at: folder))

        FileCopier.removeTemporaryFolder(folder)

        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        // The target of a link in it is left alone.
        var info = stat()
        XCTAssertEqual(lstat(outside.path, &info), 0)
        XCTAssertNotEqual(info.st_flags & UInt32(UF_IMMUTABLE), 0)
    }

    private func chmodTool(_ arguments: Any...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/chmod")
        process.arguments = arguments.map { ($0 as? URL)?.path ?? "\($0)" }
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testFailedCopyLeavesNothingBehind() throws {
        // The second file cannot be read, so the copy fails half-way.
        try tree.file("source/a.txt")
        let unreadable = try tree.file("source/b.txt")
        chmod(unreadable.path, 0)
        let source = tree.root.appendingPathComponent("source")
        let folder = try tree.folder("target")
        let readOnly = try tree.folder("read only")
        chmod(readOnly.path, 0o555)
        defer { chmod(readOnly.path, 0o755) }

        XCTAssertThrowsError(try paste(source, into: folder))
        XCTAssertThrowsError(try paste(tree.root.appendingPathComponent("missing"), into: folder))
        XCTAssertThrowsError(try paste(try tree.file("c.txt"), into: readOnly))

        XCTAssertEqual(try names(in: folder), [])
        XCTAssertEqual(try names(in: readOnly), [])
    }
}
