// MARK: - LocationTests.swift
// FolderLinkResolver and the name lookup of FinderSidebarLocations.

import XCTest

final class LocationTests: XCTestCase {
    func testSidebarRowsMatchLocationsInOrder() {
        let locations = [("Work", "/a/Work"), ("Other", "/Other"), ("Work", "/b/Work")].map {
            FinderSidebarLocations.Location(name: $0.0, url: URL(fileURLWithPath: $0.1))
        }
        func path(_ name: String, _ occurrence: Int) -> String? {
            FinderSidebarLocations.location(named: name, occurrence: occurrence, in: locations)?.url.path
        }

        XCTAssertEqual(path("Work", 0), "/a/Work")
        XCTAssertEqual(path("Work", 1), "/b/Work")
        // More rows than locations: a tag with the name of a folder.
        XCTAssertNil(path("Work", 2))
        XCTAssertNil(path("Other", 1))
        XCTAssertNil(path("Tag", 0))
    }

    func testSymbolicLinkToPackageIsNotAFolder() throws {
        let tree = try TemporaryTree()
        let folder = try tree.folder("folder")
        let package = try tree.folder("Some.app")
        for target in [folder, package] {
            let link = tree.root.appendingPathComponent("link to \(target.lastPathComponent)")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        }

        XCTAssertTrue(FolderLinkResolver.isFolder(tree.root.appendingPathComponent("link to folder").path))
        XCTAssertFalse(FolderLinkResolver.isFolder(tree.root.appendingPathComponent("link to Some.app").path))
        XCTAssertFalse(FolderLinkResolver.isFolder(package.path))
    }
}
