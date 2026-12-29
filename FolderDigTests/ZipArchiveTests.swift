// MARK: - ZipArchiveTests.swift

import XCTest
import zlib

final class ZipArchiveTests: XCTestCase {
    private var tree: TemporaryTree!

    override func setUpWithError() throws {
        tree = try TemporaryTree()
    }

    override func tearDown() {
        tree = nil
    }

    // MARK: Listing

    func testListsFoldersOfArchiveMadeByZip() throws {
        try write("top", to: "source/readme.txt")
        try write("inner", to: "source/docs/deep/b.txt")
        try tree.folder("source/empty")
        try tree.file("source/.hidden")
        let archive = try ZipArchive(url: makeArchive(tool: "/usr/bin/zip", ["-qr", "../a.zip", "."]))

        XCTAssertEqual(names(archive, ""), ["docs", "empty", "readme.txt"])
        XCTAssertEqual(names(archive, "docs"), ["deep"])
        XCTAssertEqual(names(archive, "docs/deep"), ["b.txt"])
        XCTAssertEqual(names(archive, "empty"), [])
        XCTAssertEqual(
            archive.listEntries(of: "", options: ScanOptions(showsHiddenFiles: true)).count, 4
        )
    }

    func testDerivesFoldersWithoutRecords() throws {
        let archive = try open([Item("x/y/a.txt"), Item("x/b.txt")])

        XCTAssertEqual(names(archive, ""), ["x"])
        XCTAssertEqual(names(archive, "x"), ["y", "b.txt"])
        XCTAssertTrue(try XCTUnwrap(archive.listEntries(of: "", options: ScanOptions()).first).isFolder)
    }

    func testSortsByDateNewestFirst() throws {
        func item(_ name: String, year: UInt32, month: UInt32 = 1, day: UInt32 = 1, time: UInt32 = 0) -> Item {
            var item = Item(name)
            item.dosDateTime = (year - 1980) << 25 | month << 21 | day << 16 | time
            return item
        }
        let archive = try open([
            item("a.txt", year: 2001), item("b.txt", year: 2026, time: 10 << 11), item("c.txt", year: 2026, time: 11 << 11),
            item("invalid.txt", year: 2030, month: 13), item("feb30.txt", year: 2030, month: 2, day: 30), Item("zero.txt"),
        ])

        for order in [ListingSortOrder.dateModified, .dateAdded] {
            XCTAssertEqual(
                archive.listEntries(of: "", options: ScanOptions(sortOrder: order)).map(\.name),
                ["c.txt", "b.txt", "a.txt", "feb30.txt", "invalid.txt", "zero.txt"]
            )
        }
        XCTAssertEqual(names(archive, "").first, "a.txt")
    }

    func testSortsFoldersByTheirRecordedDate() throws {
        func item(_ name: String, year: UInt32) -> Item {
            var item = Item(name)
            item.dosDateTime = (year - 1980) << 25 | 1 << 21 | 1 << 16
            return item
        }
        let archive = try open([item("A/", year: 2001), item("Z/", year: 2026), item("derived/a.txt", year: 2030)])

        XCTAssertEqual(
            archive.listEntries(of: "", options: ScanOptions(sortOrder: .dateModified)).map(\.name),
            ["Z", "A", "derived"]
        )
    }

    func testNamesThatDifferOnlyInNormalizationStaySeparate() throws {
        let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
        let archive = try open([
            Item("\(composed).txt", contents: "one"), Item("\(decomposed).txt", contents: "three"),
            Item("\(composed)/a.txt"), Item("\(decomposed)/b.txt"),
        ])

        XCTAssertEqual(names(archive, "").count, 4)
        XCTAssertEqual(try contents(of: "\(composed).txt", in: archive), "one")
        XCTAssertEqual(try contents(of: "\(decomposed).txt", in: archive), "three")
        XCTAssertEqual(names(archive, composed), ["a.txt"])
        XCTAssertEqual(names(archive, decomposed), ["b.txt"])
    }

    func testDotBeforeCombiningMarkIsHidden() throws {
        let archive = try open([Item(".\u{301}hidden.txt"), Item("a.txt")])
        XCTAssertEqual(names(archive, ""), ["a.txt"])
        XCTAssertEqual(archive.listEntries(of: "", options: ScanOptions(showsHiddenFiles: true)).count, 2)
    }

    func testMacMetadataFolderIsHidden() throws {
        let archive = try open([Item("a.txt"), Item("__MACOSX/._a.txt")])
        XCTAssertEqual(names(archive, ""), ["a.txt"])
    }

    func testNamesWithoutUTF8MarkAreDecoded() throws {
        let shiftJIS = try XCTUnwrap("資料/表示.txt".data(using: .shiftJIS))
        XCTAssertEqual(names(try open([Item(rawName: [UInt8](shiftJIS))]), "資料"), ["表示.txt"])
        XCTAssertEqual(names(try open([Item("資料/表示.txt")]), "資料"), ["表示.txt"])
        // "é.txt" in code page 437 is neither UTF-8 nor code page 932.
        XCTAssertEqual(names(try open([Item(rawName: [0x82] + Array(".txt".utf8))]), ""), ["é.txt"])
    }

    func testPathsLeavingTheArchiveAreDropped() throws {
        let archive = try open([
            Item("../evil.txt"), Item("a/../../evil.txt"), Item("/abs.txt"), Item("./dot.txt"), Item("a/\u{301}b"),
        ])
        XCTAssertEqual(names(archive, ""), ["a", "abs.txt", "dot.txt"])
        XCTAssertEqual(names(archive, "a"), ["\u{301}b"])
    }

    func testPrecedingDataIsAccepted() throws {
        let data = Data("#!/bin/sh\n".utf8) + makeZip([Item("a.txt", contents: "hello")])
        let archive = try ZipArchive(url: save(data))
        XCTAssertEqual(try contents(of: "a.txt", in: archive), "hello")
    }

    func testEmptyAndDamagedArchives() throws {
        XCTAssertEqual(names(try open([]), ""), [])
        XCTAssertThrowsError(try ZipArchive(url: save(Data())))
        XCTAssertThrowsError(try ZipArchive(url: save(Data("not a zip archive, just text".utf8))))

        // No single corrupted byte may crash the reader.
        let valid = [UInt8](makeZip([Item("folder/a.txt", contents: "hello"), Item("b.txt")]))
        for index in valid.indices {
            for value in [UInt8(0), 0x7F, 0xFF] {
                var bytes = valid
                bytes[index] = value
                guard let archive = try? ZipArchive(url: save(Data(bytes))) else { continue }
                _ = try? contents(of: "folder/a.txt", in: archive)
            }
        }
    }

    func testLongNestedPathsCannotExhaustMemory() throws {
        let component = String(repeating: "x", count: 320)
        let items = (0..<40).map { index in
            Item("\(index)/" + Array(repeating: component, count: 199).joined(separator: "/"))
        }
        XCTAssertEqual(names(try open([items[0]]), ""), ["0"])
        XCTAssertThrowsError(try open(items)) { XCTAssertEqual($0 as? ZipArchiveError, .damaged) }
    }

    // MARK: Extraction

    func testExtractsDeflatedAndStoredFiles() throws {
        let long = String(repeating: "folderDig ", count: 200_000)
        try write(long, to: "source/long.txt")
        try write("", to: "source/empty.txt")
        for (index, level) in ["-9", "-0"].enumerated() {
            let url = try makeArchive(tool: "/usr/bin/zip", ["-qr", level, "../\(index).zip", "."], name: "\(index).zip")
            let archive = try ZipArchive(url: url)
            XCTAssertEqual(try contents(of: "long.txt", in: archive), long)
            XCTAssertEqual(try contents(of: "empty.txt", in: archive), "")
        }
    }

    func testReadsZip64ArchiveFromStreamedInput() throws {
        // zip reading from a pipe cannot know the size, so it writes ZIP64 records.
        let url = tree.root.appendingPathComponent("stream.zip")
        try run("/bin/sh", ["-c", "printf hello | /usr/bin/zip -q -fz \"$1\" -", "sh", url.path])
        XCTAssertEqual(try contents(of: "-", in: ZipArchive(url: url)), "hello")
    }

    func testExtractedFileKeepsQuarantineAndIsNotExecutable() throws {
        try write("#!/bin/sh\n", to: "source/run.sh")
        let script = tree.root.appendingPathComponent("source/run.sh")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let url = try makeArchive(tool: "/usr/bin/zip", ["-qr", "../a.zip", "."])
        let mark = Array("0083;00000000;Test;".utf8)
        XCTAssertEqual(setxattr(url.path, "com.apple.quarantine", mark, mark.count, 0, 0), 0)
        let archive = try ZipArchive(url: url)

        for (isReadOnly, permissions) in [(true, 0o400), (false, 0o600)] {
            let file = try archive.extractFile(at: "run.sh", into: newFolder(), isReadOnly: isReadOnly)
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            XCTAssertEqual(attributes[.posixPermissions] as? Int, permissions)
            XCTAssertGreaterThan(getxattr(file.path, "com.apple.quarantine", nil, 0, 0, 0), 0)
        }
    }

    func testRejectsFilesThatCannotBeExtracted() throws {
        try write("secret", to: "source/secret.txt")
        let encrypted = try ZipArchive(url: makeArchive(tool: "/usr/bin/zip", ["-qr", "-P", "pw", "../a.zip", "."]))
        assertExtraction(of: "secret.txt", in: encrypted, fails: .encrypted)

        assertExtraction(
            of: "a", in: try open([Item("a", contents: "x", method: 12)]), fails: .unsupportedCompression
        )
        assertExtraction(of: "a", in: try open([Item("a", contents: "x", checksum: 1)]), fails: .damaged)
        assertExtraction(of: "a", in: try open([Item("a", contents: "long", declaredSize: 1)]), fails: .damaged)
        assertExtraction(of: "a", in: try open([Item("a", contents: "x", method: 8)]), fails: .damaged)
    }

    func testSymbolicLinksAreNotExtracted() throws {
        try tree.folder("source")
        try FileManager.default.createSymbolicLink(
            atPath: tree.root.appendingPathComponent("source/link").path, withDestinationPath: "/etc/hosts"
        )
        let archive = try ZipArchive(url: makeArchive(tool: "/usr/bin/zip", ["-qry", "../a.zip", "."]))

        XCTAssertEqual(archive.listEntries(of: "", options: ScanOptions()).first?.typeIdentifier, "public.symlink")
        assertExtraction(of: "link", in: archive, fails: .damaged)
    }

    // MARK: Helpers

    private struct Item {
        var name: [UInt8]
        var contents: [UInt8]
        var method: UInt16
        var checksum: UInt32
        var declaredSize: Int
        /// MS-DOS date (high 16 bits) and time (low 16 bits).
        var dosDateTime: UInt32 = 0

        init(rawName: [UInt8], contents: String = "", method: UInt16 = 0, checksum: UInt32? = nil, declaredSize: Int? = nil) {
            name = rawName
            self.contents = Array(contents.utf8)
            self.method = method
            self.checksum = checksum ?? ZipDirectoryParser.checksum(of: self.contents)
            self.declaredSize = declaredSize ?? self.contents.count
        }

        init(_ name: String, contents: String = "", method: UInt16 = 0, checksum: UInt32? = nil, declaredSize: Int? = nil) {
            self.init(rawName: Array(name.utf8), contents: contents, method: method, checksum: checksum, declaredSize: declaredSize)
        }
    }

    /// Builds an archive of stored files, without the UTF-8 mark on their names.
    private func makeZip(_ items: [Item]) -> Data {
        var files = Data()
        var directory = Data()
        for item in items {
            let offset = files.count
            let common = le16(0) + le16(item.method) + le32(item.dosDateTime) + le32(item.checksum)
                + le32(UInt32(item.contents.count)) + le32(UInt32(item.declaredSize))
                + le16(UInt16(item.name.count)) + le16(0)
            files += le32(0x0403_4b50) + le16(20) + common + item.name + item.contents
            directory += le32(0x0201_4b50) + le16(0x0314) + le16(20) + common
                + le16(0) + le16(0) + le16(0) + le32(0) + le32(UInt32(offset)) + item.name
        }
        let count = le16(UInt16(items.count))
        return files + directory + Data(
            le32(0x0605_4b50) + le16(0) + le16(0) + count + count
                + le32(UInt32(directory.count)) + le32(UInt32(files.count)) + le16(0)
        )
    }

    private func le16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8(value >> 8)]
    }

    private func le32(_ value: UInt32) -> [UInt8] {
        le16(UInt16(value & 0xFFFF)) + le16(UInt16(value >> 16))
    }

    private func open(_ items: [Item]) throws -> ZipArchive {
        try ZipArchive(url: save(makeZip(items)))
    }

    private func save(_ data: Data) throws -> URL {
        let url = tree.root.appendingPathComponent("made.zip")
        try data.write(to: url)
        return url
    }

    private func names(_ archive: ZipArchive, _ folder: String) -> [String] {
        archive.listEntries(of: folder, options: ScanOptions()).map(\.name)
    }

    private func newFolder() throws -> URL {
        try tree.folder("out-\(UUID().uuidString)")
    }

    private func contents(of path: String, in archive: ZipArchive) throws -> String {
        let file = try archive.extractFile(at: path, into: newFolder(), isReadOnly: true)
        return try String(contentsOf: file, encoding: .utf8)
    }

    private func assertExtraction(
        of path: String, in archive: ZipArchive, fails expected: ZipArchiveError, line: UInt = #line
    ) {
        do {
            let folder = try newFolder()
            XCTAssertThrowsError(
                try archive.extractFile(at: path, into: folder, isReadOnly: true), line: line
            ) { XCTAssertEqual($0 as? ZipArchiveError, expected, line: line) }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], line: line)
        } catch {
            XCTFail("\(error)", line: line)
        }
    }

    private func write(_ text: String, to relativePath: String) throws {
        try Data(text.utf8).write(to: tree.file(relativePath))
    }

    private func makeArchive(tool: String, _ arguments: [String], name: String = "a.zip") throws -> URL {
        try run(tool, arguments, in: tree.root.appendingPathComponent("source"))
        return tree.root.appendingPathComponent(name)
    }

    private func run(_ tool: String, _ arguments: [String], in folder: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
}
