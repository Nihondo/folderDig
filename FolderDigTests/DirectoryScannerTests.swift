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

    func testSortsByModificationDateNewestFirst() throws {
        try setModificationDate(100, of: tree.file("a.txt"))
        try setModificationDate(300, of: tree.file("b.txt"))
        try setModificationDate(200, of: tree.file("d10.txt"))
        try setModificationDate(200, of: tree.file("d2.txt"))
        try setModificationDate(400, of: tree.folder("folder"))

        XCTAssertEqual(try names(sortedBy: .dateModified), ["folder", "b.txt", "d2.txt", "d10.txt", "a.txt"])
        try setModificationDate(50, of: tree.root.appendingPathComponent("folder"))
        XCTAssertEqual(try names(sortedBy: .dateModified).first, "folder", "Folders stay first")
        XCTAssertEqual(try names(sortedBy: .dateModified, foldersFirst: false).last, "folder")
    }

    func testModificationDatesAreNotCached() throws {
        let old = try tree.file("old.txt")
        try setModificationDate(100, of: old)
        try setModificationDate(200, of: tree.file("new.txt"))
        XCTAssertEqual(try names(sortedBy: .dateModified), ["new.txt", "old.txt"])
        let loads = scanner.cache.loadCount

        try setModificationDate(300, of: old)

        XCTAssertEqual(try names(sortedBy: .dateModified), ["old.txt", "new.txt"])
        XCTAssertEqual(scanner.cache.loadCount, loads, "The listing itself still comes from the cache")
    }

    func testSortsByAddedDateNewestFirst() {
        func entry(_ name: String, _ added: TimeInterval?) -> DirectoryEntry {
            DirectoryEntry(
                name: name, path: "/" + name, isFolder: false, isHidden: false, typeIdentifier: nil,
                addedDate: added.map { Date(timeIntervalSince1970: $0) }
            )
        }
        let entries = [entry("a", nil), entry("b", 1), entry("c", 3), entry("d", 2)]

        let sorted = DirectoryScanner.arrange(entries, options: ScanOptions(sortOrder: .dateAdded))

        XCTAssertEqual(sorted.map(\.name), ["c", "d", "b", "a"])
    }

    func testAddedDateIsRead() throws {
        try tree.file("a.txt")
        XCTAssertNotNil(try scanner.listEntries(of: tree.root, options: ScanOptions()).first?.addedDate)
    }

    private func names(sortedBy order: ListingSortOrder, foldersFirst: Bool = true) throws -> [String] {
        let options = ScanOptions(foldersFirst: foldersFirst, sortOrder: order)
        return try scanner.listEntries(of: tree.root, options: options).map(\.name)
    }

    private func setModificationDate(_ seconds: TimeInterval, of url: URL) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path
        )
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
