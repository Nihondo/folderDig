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

    func testMissingDirectoryThrows() {
        let cache = DirectoryListingCache()
        let missing = tree.root.appendingPathComponent("missing", isDirectory: true)

        XCTAssertThrowsError(try cache.listing(of: missing))
    }
}
