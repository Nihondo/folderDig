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

    func testPackagesAreRecognized() throws {
        let tree = try TemporaryTree()
        let package = try tree.folder("Some.app")
        let link = tree.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: package)

        XCTAssertTrue(FolderLinkResolver.isPackage(package))
        XCTAssertTrue(FolderLinkResolver.isPackage(link))
        XCTAssertFalse(FolderLinkResolver.isPackage(try tree.folder("folder")))
        // A file with the extension of a package is not one.
        XCTAssertFalse(FolderLinkResolver.isPackage(try tree.file("File.app")))
        XCTAssertFalse(FolderLinkResolver.isPackage(tree.root.appendingPathComponent("missing.app")))
    }

    func testParentFolder() {
        func parent(_ path: String) -> String? {
            FolderLinkResolver.parentFolder(of: URL(fileURLWithPath: path))?.path
        }

        XCTAssertEqual(parent("/a/b"), "/a")
        XCTAssertEqual(parent("/a/b/"), "/a")
        XCTAssertEqual(parent("/a/archive.zip"), "/a")
        XCTAssertEqual(parent("/Users"), "/")
        XCTAssertNil(parent("/"))
        // The list of disks is the top for an external disk.
        XCTAssertEqual(parent("/Volumes/Disk"), "/Volumes")
        XCTAssertNil(parent("/Volumes"))
    }

    func testParentFolderStopsAtICloudDrive() {
        let iCloudDrive = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)

        XCTAssertNil(FolderLinkResolver.parentFolder(of: iCloudDrive))
        XCTAssertEqual(
            FolderLinkResolver.parentFolder(of: iCloudDrive.appendingPathComponent("folder"))?.path,
            iCloudDrive.path
        )
    }
}
