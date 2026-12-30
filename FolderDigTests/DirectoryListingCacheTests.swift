// MARK: - DirectoryListingCacheTests.swift

import XCTest

final class DirectoryListingCacheTests: XCTestCase {
    private var tree: TemporaryTree!

    override func setUpWithError() throws {
        tree = try TemporaryTree()
    }

    override func tearDown() {
        tree = nil
    }

    func testUnchangedDirectoryIsServedFromCache() throws {
        try tree.file("a.txt")
        let cache = DirectoryListingCache()

        _ = try cache.listing(of: tree.root)
        _ = try cache.listing(of: tree.root)

        XCTAssertEqual(cache.loadCount, 1)
    }

    func testChangedDirectoryIsReloaded() throws {
        try tree.file("a.txt")
        let cache = DirectoryListingCache()
        let first = try cache.listing(of: tree.root)

        try tree.file("b.txt")
        let second = try cache.listing(of: tree.root)

        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(second.count, 2)
        XCTAssertEqual(cache.loadCount, 2)
    }

    func testLeastRecentlyUsedDirectoryIsEvicted() throws {
        let a = try tree.folder("a")
        let b = try tree.folder("b")
        let c = try tree.folder("c")
        let cache = DirectoryListingCache(capacity: 2)

        _ = try cache.listing(of: a)
        _ = try cache.listing(of: b)
        _ = try cache.listing(of: a) // a is now more recent than b
        _ = try cache.listing(of: c) // evicts b

        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.loadCount, 3)
        _ = try cache.listing(of: a)
        XCTAssertEqual(cache.loadCount, 3, "a must still be cached")
        _ = try cache.listing(of: b)
        XCTAssertEqual(cache.loadCount, 4, "b must have been evicted")
    }

    func testSymbolicLinkListsItsTarget() throws {
        let file = try tree.file("folder/file.txt")
        let link = tree.root.appendingPathComponent("link")
        let linkToLink = tree.root.appendingPathComponent("link to link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file.deletingLastPathComponent())
        try FileManager.default.createSymbolicLink(at: linkToLink, withDestinationURL: link)
        let cache = DirectoryListingCache()

        for url in [link, linkToLink] {
            let entries = try cache.listing(of: url)
            XCTAssertEqual(entries.map(\.name), ["file.txt"])
            XCTAssertTrue(try XCTUnwrap(entries.first).path.hasSuffix("/folder/file.txt"))
        }
    }

    func testRetargetedLinkListsItsNewTarget() throws {
        // Same names and same modification time, as copies of one folder can have.
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let targets = try ["A", "B"].map { try tree.file("\($0)/shared.txt").deletingLastPathComponent() }
        for target in targets {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
        }
        let link = tree.root.appendingPathComponent("link")
        let cache = DirectoryListingCache()

        for target in targets {
            try? FileManager.default.removeItem(at: link)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            let path = try XCTUnwrap(try cache.listing(of: link).first).path
            XCTAssertTrue(path.hasSuffix("/\(target.lastPathComponent)/shared.txt"), path)
        }
    }

    func testSystemLinkInPrivateFolderIsListed() throws {
        XCTAssertNoThrow(try DirectoryListingCache().listing(of: URL(fileURLWithPath: "/etc")))
        XCTAssertNoThrow(try DirectoryListingCache().listing(of: URL(fileURLWithPath: "/private/etc")))
    }

    func testMissingDirectoryThrows() {
        let cache = DirectoryListingCache()
        let missing = tree.root.appendingPathComponent("missing", isDirectory: true)

        XCTAssertThrowsError(try cache.listing(of: missing))
    }
}
