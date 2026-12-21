// MARK: - DirectoryScannerTests.swift

import XCTest

final class DirectoryScannerTests: XCTestCase {
    private var tree: TemporaryTree!
    private let scanner = DirectoryScanner()

    override func setUpWithError() throws {
        tree = try TemporaryTree()
    }

    override func tearDown() {
        tree = nil
    }

    func testListsFoldersFirstInFinderOrder() throws {
        try tree.file("b10.txt")
        try tree.file("b2.txt")
        try tree.folder("zeta")
        try tree.folder("Alpha")

        let names = try scanner.listEntries(of: tree.root, options: ScanOptions()).map(\.name)

        XCTAssertEqual(names, ["Alpha", "zeta", "b2.txt", "b10.txt"])
    }

    func testFoldersFirstCanBeDisabled() throws {
        try tree.file("a.txt")
        try tree.folder("b")

        let options = ScanOptions(foldersFirst: false)
        let names = try scanner.listEntries(of: tree.root, options: options).map(\.name)

        XCTAssertEqual(names, ["a.txt", "b"])
    }

    func testHiddenFilesAreSkippedUnlessRequested() throws {
        try tree.file(".secret")
        try tree.file("visible.txt")

        let hidden = try scanner.listEntries(of: tree.root, options: ScanOptions()).map(\.name)
        let shown = try scanner.listEntries(of: tree.root, options: ScanOptions(showsHiddenFiles: true)).map(\.name)

        XCTAssertEqual(hidden, ["visible.txt"])
        XCTAssertEqual(Set(shown), [".secret", "visible.txt"])
    }

    func testSymbolicLinksAreListedAsLinksNotFolders() throws {
        let target = try tree.folder("target")
        let link = tree.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let entries = try scanner.listEntries(of: tree.root, options: ScanOptions())

        let entry = try XCTUnwrap(entries.first { $0.name == "link" })
        XCTAssertFalse(entry.isFolder)
        XCTAssertEqual(entry.typeIdentifier, "public.symlink")
    }

    func testPackagesAreListedAsFiles() throws {
        try tree.file("Tool.app/Contents/Info.plist")

        let entries = try scanner.listEntries(of: tree.root, options: ScanOptions())

        let app = try XCTUnwrap(entries.first)
        XCTAssertFalse(app.isFolder)
    }

    func testUnreadableFolderThrows() {
        let missing = tree.root.appendingPathComponent("missing", isDirectory: true)

        XCTAssertThrowsError(try scanner.listEntries(of: missing, options: ScanOptions()))
    }

    func testEmptyFolderListsNothing() throws {
        let empty = try tree.folder("empty")

        XCTAssertEqual(try scanner.listEntries(of: empty, options: ScanOptions()), [])
    }
}
