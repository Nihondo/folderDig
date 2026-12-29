// MARK: - ZipArchive.swift
// A ZIP file browsed like a folder. Opening it reads only the central directory; a file inside is
// extracted only when it is used.

import Compression
import Darwin
import Foundation
import UniformTypeIdentifiers
import zlib

/// A path in an archive, compared by its bytes. Equal strings can differ in their Unicode normalization,
/// and an archive can hold a file for each form.
private struct ArchivePath: Hashable {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        let isEqual = lhs.text.utf8.withContiguousStorageIfAvailable { left in
            rhs.text.utf8.withContiguousStorageIfAvailable { right in
                left.count == right.count
                    && (left.isEmpty || memcmp(left.baseAddress!, right.baseAddress!, left.count) == 0)
            }
        }
        return (isEqual ?? nil) ?? lhs.text.utf8.elementsEqual(rhs.text.utf8)
    }

    func hash(into hasher: inout Hasher) {
        var text = text
        text.withUTF8 { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
    }
}

final class ZipArchive: Sendable {
    let url: URL
    /// Folders are included if the archive has a record for them.
    private let recordsByPath: [ArchivePath: ZipRecord]
    /// Paths of the direct children of each folder; "" is the top level.
    private let childPaths: [ArchivePath: [String]]

    private static let chunkSize = 256 << 10
    private static let quarantineAttribute = "com.apple.quarantine"
    /// Limit for the paths kept in memory. Long, deeply nested names would otherwise take about a
    /// hundred times their size in the archive.
    private static let maxPathBytes = 128 << 20
    /// Approximate cost of keeping one path, besides its text.
    private static let pathOverhead = 64

    init(url: URL) throws {
        guard !url.isCloudPlaceholder else { throw ZipArchiveError.notDownloaded }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }

        var recordsByPath: [ArchivePath: ZipRecord] = [:]
        var childPaths: [ArchivePath: [String]] = [ArchivePath(""): []]
        var listedPaths: Set<ArchivePath> = [ArchivePath("")]
        var pathBytes = 0
        for record in try ZipDirectoryParser.records(in: file) {
            var path = record.path
            if record.isFolder {
                childPaths[ArchivePath(path), default: []] += []
            }
            recordsByPath[ArchivePath(path)] = record
            // Many archives have no records for folders, so derive them from the paths.
            while listedPaths.insert(ArchivePath(path)).inserted {
                pathBytes += path.utf8.count + Self.pathOverhead
                guard pathBytes <= Self.maxPathBytes else { throw ZipArchiveError.damaged }
                let parent = Self.parentPath(of: path)
                childPaths[ArchivePath(parent), default: []].append(path)
                path = parent
            }
        }
        self.url = url
        self.recordsByPath = recordsByPath
        self.childPaths = childPaths
    }

    // MARK: Listing

    /// Children of a folder in the archive ("" is the top level), filtered and sorted for display.
    /// `path` of each entry is its path in the archive.
    func listEntries(of folder: String, options: ScanOptions) -> [DirectoryEntry] {
        var typesByExtension: [String: String] = [:]
        let entries = (childPaths[ArchivePath(folder)] ?? []).map { path in
            let record = recordsByPath[ArchivePath(path)]
            let name = Self.fileName(of: path)
            let isFolder = childPaths[ArchivePath(path)] != nil
            let type: String?
            if isFolder {
                type = UTType.folder.identifier
            } else if record?.isSymbolicLink == true {
                type = UTType.symbolicLink.identifier
            } else {
                let fileExtension = (name as NSString).pathExtension
                type = typesByExtension[fileExtension] ?? UTType(filenameExtension: fileExtension)?.identifier
                typesByExtension[fileExtension] = type
            }
            // An archive does not record when an item was added, so that order uses this date too.
            let date = options.sortOrder == .name ? nil : record?.modificationDate
            return DirectoryEntry(
                name: name,
                path: path,
                isFolder: isFolder,
                // macOS stores extended attributes of the archived files in "__MACOSX".
                // A "." before a combining mark is not equal to the character ".", so compare bytes.
                isHidden: name.utf8.first == UInt8(ascii: ".") || path == "__MACOSX",
                typeIdentifier: type,
                modificationDate: date,
                addedDate: date
            )
        }
        return DirectoryScanner.arrange(entries, options: options)
    }

    // These compare bytes: a "/" followed by a combining mark is not equal to the character "/".

    private static func parentPath(of path: String) -> String {
        path.utf8.lastIndex(of: UInt8(ascii: "/")).map { String(path[..<$0]) } ?? ""
    }

    private static func fileName(of path: String) -> String {
        path.utf8.lastIndex(of: UInt8(ascii: "/")).map { String(path[path.utf8.index(after: $0)...]) } ?? path
    }

    // MARK: Extraction

    /// The size a file has once it is extracted, as the archive declares it.
    func fileSize(at path: String) -> UInt64? {
        recordsByPath[ArchivePath(path)]?.uncompressedSize
    }

    /// Extracts one file into `directory` under its own name and returns its URL. The file gets the
    /// archive's quarantine attribute and never the executable bit, so extracting does not
    /// bypass Gatekeeper.
    func extractFile(at path: String, into directory: URL, isReadOnly: Bool) throws -> URL {
        guard let record = recordsByPath[ArchivePath(path)], childPaths[ArchivePath(path)] == nil, !record.isSymbolicLink else {
            throw ZipArchiveError.damaged
        }
        guard !record.isEncrypted else { throw ZipArchiveError.encrypted }

        let source = try FileHandle(forReadingFrom: url)
        defer { try? source.close() }
        let quarantine = try Self.quarantine(of: source)
        let header = try source.bytes(at: record.headerOffset, count: ZipDirectoryParser.localHeaderSize)
        guard header.uint32(0) == ZipDirectoryParser.localHeaderSignature else { throw ZipArchiveError.damaged }
        let dataOffset = record.headerOffset
            + UInt64(ZipDirectoryParser.localHeaderSize)
            + UInt64(header.uint16(26)) + UInt64(header.uint16(28))
        try source.seek(toOffset: dataOffset)

        let destination = directory.appendingPathComponent(Self.fileName(of: path), isDirectory: false)
        try Data().write(to: destination, options: .withoutOverwriting)
        do {
            let output = CheckedOutput(file: try FileHandle(forWritingTo: destination), limit: record.uncompressedSize)
            defer { output.close() }
            try Self.copyContents(of: record, from: source, to: output)
            guard output.count == record.uncompressedSize, output.checksum == record.checksum else {
                throw ZipArchiveError.damaged
            }
            if let quarantine {
                try Self.setQuarantine(quarantine, on: destination)
            }
            try FileManager.default.setAttributes(
                [.posixPermissions: isReadOnly ? 0o400 : 0o600],
                ofItemAtPath: destination.path
            )
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }

    private static func copyContents(of record: ZipRecord, from source: FileHandle, to output: CheckedOutput) throws {
        switch record.method {
        case 0:
            try readChunks(record.compressedSize, from: source, output.write)
        case 8:
            do {
                let filter = try OutputFilter(.decompress, using: .zlib) { data in
                    if let data { try output.write(data) }
                }
                try readChunks(record.compressedSize, from: source) { try filter.write($0) }
                try filter.finalize()
            } catch is FilterError {
                throw ZipArchiveError.damaged
            }
        default:
            throw ZipArchiveError.unsupportedCompression
        }
    }

    private static func readChunks(_ size: UInt64, from source: FileHandle, _ body: (Data) throws -> Void) throws {
        var remaining = size
        while remaining > 0 {
            try autoreleasepool {
                let count = Int(min(remaining, UInt64(chunkSize)))
                guard let data = try source.read(upToCount: count), !data.isEmpty else {
                    throw ZipArchiveError.damaged
                }
                try body(data)
                remaining -= UInt64(data.count)
            }
        }
    }

    /// The quarantine attribute of the open archive, or `nil` if it has none. Any other failure is an
    /// error, so that a file is never extracted without the attribute by mistake.
    private static func quarantine(of file: FileHandle) throws -> [UInt8]? {
        let size = fgetxattr(file.fileDescriptor, quarantineAttribute, nil, 0, 0, 0)
        guard size >= 0 else {
            let code = errno
            if code == ENOATTR || code == ENOTSUP { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        var value = [UInt8](repeating: 0, count: size)
        guard fgetxattr(file.fileDescriptor, quarantineAttribute, &value, size, 0, 0) == size else {
            throw POSIXError(.EIO)
        }
        return value
    }

    private static func setQuarantine(_ value: [UInt8], on destination: URL) throws {
        guard setxattr(destination.path, quarantineAttribute, value, value.count, 0, 0) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

/// Writes extracted data, tracking its size and CRC-32. Stops as soon as the data exceeds the size the
/// archive declares.
private final class CheckedOutput {
    private let file: FileHandle
    private let limit: UInt64
    private(set) var count: UInt64 = 0
    private(set) var checksum: UInt32 = 0

    init(file: FileHandle, limit: UInt64) {
        self.file = file
        self.limit = limit
    }

    func write(_ data: Data) throws {
        guard !data.isEmpty else { return }
        count += UInt64(data.count)
        guard count <= limit else { throw ZipArchiveError.damaged }
        checksum = data.withUnsafeBytes { buffer in
            let bytes = buffer.bindMemory(to: UInt8.self)
            return UInt32(truncatingIfNeeded: crc32(uLong(checksum), bytes.baseAddress, uInt(bytes.count)))
        }
        try file.write(contentsOf: data)
    }

    func close() {
        try? file.close()
    }
}
