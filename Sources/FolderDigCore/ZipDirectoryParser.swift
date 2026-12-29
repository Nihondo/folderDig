// MARK: - ZipDirectoryParser.swift
// Reads the central directory of a ZIP file (including ZIP64), without touching the file data.
// The input is untrusted: every offset and length is checked before use.

import Foundation
import zlib

enum ZipArchiveError: Error, Equatable {
    /// The file is a cloud placeholder; reading it would download the whole archive.
    case notDownloaded
    case damaged
    case encrypted
    case unsupportedCompression
}

/// One record of the central directory, with its path normalized to "folder/file".
struct ZipRecord: Sendable, Equatable {
    var path: String
    var isFolder: Bool
    var isSymbolicLink: Bool
    var isEncrypted: Bool
    var method: UInt16
    var checksum: UInt32
    var compressedSize: UInt64
    var uncompressedSize: UInt64
    /// Position of the local header in the file.
    var headerOffset: UInt64
    /// MS-DOS date (high 16 bits) and time (low 16 bits), in the local time of the archive's maker.
    var dosDateTime: UInt32

    /// `dosDateTime` read as this Mac's local time, or `nil` if it is not a valid date.
    var modificationDate: Date? {
        let date = Int(dosDateTime >> 16)
        let time = Int(dosDateTime & 0xFFFF)
        let components = DateComponents(
            calendar: Calendar(identifier: .gregorian),
            year: 1980 + (date >> 9), month: (date >> 5) & 0xF, day: date & 0x1F,
            hour: time >> 11, minute: (time >> 5) & 0x3F, second: (time & 0x1F) * 2
        )
        return components.isValidDate ? components.date : nil
    }
}

enum ZipDirectoryParser {
    static let localHeaderSignature: UInt32 = 0x0403_4b50
    static let localHeaderSize = 30

    private static let centralSignature: UInt32 = 0x0201_4b50
    private static let centralHeaderSize = 46
    private static let endSignature: UInt32 = 0x0605_4b50
    private static let endSize = 22
    private static let zip64EndSignature: UInt32 = 0x0606_4b50
    private static let zip64EndSize = 56
    private static let zip64LocatorSignature: UInt32 = 0x0706_4b50
    private static let zip64LocatorSize = 20

    /// Limits that keep a crafted archive from using excessive memory.
    private static let maxDirectorySize: UInt64 = 64 << 20
    private static let maxPathDepth = 200

    static func records(in file: FileHandle) throws -> [ZipRecord] {
        let location = try locateDirectory(in: file)
        let bytes = try file.bytes(at: location.offset, count: Int(location.size))
        return try parse(bytes, baseOffset: location.baseOffset)
    }

    // MARK: Locating the directory

    /// `baseOffset` is the length of data placed before the archive, such as a self-extractor;
    /// the offsets stored in the archive do not count it.
    private static func locateDirectory(
        in file: FileHandle
    ) throws -> (offset: UInt64, size: UInt64, baseOffset: UInt64) {
        let fileSize = try file.seekToEnd()
        // The end record is last, followed only by a comment of up to 65,535 bytes.
        let tailSize = Int(min(fileSize, UInt64(endSize + 0xFFFF)))
        let tailStart = fileSize - UInt64(tailSize)
        let tail = try file.bytes(at: tailStart, count: tailSize)
        guard tailSize >= endSize,
              let end = stride(from: tailSize - endSize, through: 0, by: -1).first(where: {
                  tail.uint32($0) == endSignature && $0 + endSize + Int(tail.uint16($0 + 20)) <= tailSize
              })
        else { throw ZipArchiveError.damaged }

        var size = UInt64(tail.uint32(end + 12))
        var offset = UInt64(tail.uint32(end + 16))
        var directoryEnd = tailStart + UInt64(end)
        if let zip64 = try zip64End(in: file, before: directoryEnd) {
            (size, offset, directoryEnd) = zip64
        }

        guard size <= maxDirectorySize, size <= directoryEnd else { throw ZipArchiveError.damaged }
        if size == 0 {
            return (directoryEnd, 0, 0)
        }
        if offset <= directoryEnd - size,
           try file.bytes(at: offset, count: 4).uint32(0) == centralSignature {
            return (offset, size, 0)
        }
        let actualOffset = directoryEnd - size
        guard actualOffset >= offset else { throw ZipArchiveError.damaged }
        return (actualOffset, size, actualOffset - offset)
    }

    private static func zip64End(
        in file: FileHandle,
        before endOffset: UInt64
    ) throws -> (size: UInt64, offset: UInt64, directoryEnd: UInt64)? {
        guard endOffset >= UInt64(zip64LocatorSize + zip64EndSize) else { return nil }
        let locatorOffset = endOffset - UInt64(zip64LocatorSize)
        let locator = try file.bytes(at: locatorOffset, count: zip64LocatorSize)
        guard locator.uint32(0) == zip64LocatorSignature else { return nil }
        // The stored position is off when data precedes the archive; then the record is
        // expected right before the locator.
        for position in [locator.uint64(8), locatorOffset - UInt64(zip64EndSize)]
        where position <= locatorOffset - UInt64(zip64EndSize) {
            let record = try file.bytes(at: position, count: zip64EndSize)
            if record.uint32(0) == zip64EndSignature {
                return (record.uint64(40), record.uint64(48), position)
            }
        }
        throw ZipArchiveError.damaged
    }

    // MARK: Records

    private struct RawRecord {
        var name: ArraySlice<UInt8>
        var isUTF8: Bool
        var usesBackslashes: Bool
        var record: ZipRecord
    }

    private static func parse(_ bytes: [UInt8], baseOffset: UInt64) throws -> [ZipRecord] {
        var raws: [RawRecord] = []
        var position = 0
        // The entry count of the end record overflows in some large archives, so read to the end.
        while position + centralHeaderSize <= bytes.count, bytes.uint32(position) == centralSignature {
            let nameStart = position + centralHeaderSize
            let extraStart = nameStart + Int(bytes.uint16(position + 28))
            let commentStart = extraStart + Int(bytes.uint16(position + 30))
            let next = commentStart + Int(bytes.uint16(position + 32))
            guard next <= bytes.count else { throw ZipArchiveError.damaged }

            let flags = bytes.uint16(position + 8)
            let host = bytes[position + 5]
            let mode = bytes.uint32(position + 38) >> 16
            var raw = RawRecord(
                name: bytes[nameStart..<extraStart],
                isUTF8: flags & (1 << 11) != 0,
                usesBackslashes: host == 0,
                record: ZipRecord(
                    path: "",
                    isFolder: false,
                    isSymbolicLink: host == 3 && mode & 0o170000 == 0o120000,
                    isEncrypted: flags & 1 != 0,
                    method: bytes.uint16(position + 10),
                    checksum: bytes.uint32(position + 16),
                    compressedSize: UInt64(bytes.uint32(position + 20)),
                    uncompressedSize: UInt64(bytes.uint32(position + 24)),
                    headerOffset: UInt64(bytes.uint32(position + 42)),
                    dosDateTime: bytes.uint32(position + 12)
                )
            )
            applyExtraFields(bytes[extraStart..<commentStart], to: &raw)
            let (offset, overflow) = raw.record.headerOffset.addingReportingOverflow(baseOffset)
            guard !overflow else { throw ZipArchiveError.damaged }
            raw.record.headerOffset = offset
            raws.append(raw)
            position = next
        }
        guard !raws.isEmpty || bytes.isEmpty else { throw ZipArchiveError.damaged }

        let encoding = undeclaredEncoding(of: raws.lazy.filter { !$0.isUTF8 }.map(\.name))
        return raws.compactMap { raw in
            guard var name = String(bytes: raw.name, encoding: raw.isUTF8 ? .utf8 : encoding)
                ?? String(bytes: raw.name, encoding: codePage437)
            else { return nil }
            if raw.usesBackslashes {
                // Some old Windows tools write "\" although the format requires "/".
                name = name.replacingOccurrences(of: "\\", with: "/")
            }
            guard let path = normalizedPath(name) else { return nil }
            var record = raw.record
            record.path = path
            record.isFolder = name.hasSuffix("/")
            return record
        }
    }

    private static func applyExtraFields(_ extra: ArraySlice<UInt8>, to raw: inout RawRecord) {
        let bytes = Array(extra)
        var position = 0
        while position + 4 <= bytes.count {
            let start = position + 4
            let end = start + Int(bytes.uint16(position + 2))
            guard end <= bytes.count else { return }
            switch bytes.uint16(position) {
            case 0x0001: // ZIP64: holds only the values that do not fit their 32-bit field.
                var cursor = start
                for field in [\ZipRecord.uncompressedSize, \.compressedSize, \.headerOffset]
                where raw.record[keyPath: field] == 0xFFFF_FFFF && cursor + 8 <= end {
                    raw.record[keyPath: field] = bytes.uint64(cursor)
                    cursor += 8
                }
            case 0x7075: // Info-ZIP Unicode path, valid only for the name it was made from.
                if end - start > 5, bytes[start] == 1,
                   bytes.uint32(start + 1) == checksum(of: Array(raw.name)) {
                    raw.name = bytes[(start + 5)..<end]
                    raw.isUTF8 = true
                }
            default:
                break
            }
            position = end
        }
    }

    // MARK: Names

    private static let codePage437 = encoding(.dosLatinUS)
    private static let codePage932 = encoding(.dosJapanese)

    private static func encoding(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }

    /// The encoding of names that are not marked as UTF-8. macOS writes UTF-8 without the mark and
    /// Japanese Windows writes code page 932; the format's own default is code page 437.
    private static func undeclaredEncoding(of names: some Sequence<ArraySlice<UInt8>>) -> String.Encoding {
        [.utf8, codePage932].first { encoding in
            names.allSatisfy { String(bytes: $0, encoding: encoding) != nil }
        } ?? codePage437
    }

    /// Drops leading slashes and "." components. Returns `nil` for paths that leave the archive
    /// or cannot be file names.
    private static func normalizedPath(_ name: String) -> String? {
        let parts = name.unicodeScalars.split(separator: "/").map(String.init).filter { $0 != "." }
        guard !parts.isEmpty, parts.count <= maxPathDepth, !parts.contains(".."),
              !name.unicodeScalars.contains("\0")
        else { return nil }
        return parts.joined(separator: "/")
    }

    static func checksum(of bytes: [UInt8]) -> UInt32 {
        UInt32(truncatingIfNeeded: crc32(0, bytes, uInt(bytes.count)))
    }
}

extension FileHandle {
    /// Reads exactly `count` bytes; a shorter file counts as a damaged archive.
    func bytes(at offset: UInt64, count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        try seek(toOffset: offset)
        guard let data = try read(upToCount: count), data.count == count else { throw ZipArchiveError.damaged }
        return [UInt8](data)
    }
}

/// Little-endian values. The caller checks the bounds.
extension [UInt8] {
    func uint16(_ index: Int) -> UInt16 {
        UInt16(self[index]) | UInt16(self[index + 1]) << 8
    }

    func uint32(_ index: Int) -> UInt32 {
        UInt32(uint16(index)) | UInt32(uint16(index + 2)) << 16
    }

    func uint64(_ index: Int) -> UInt64 {
        UInt64(uint32(index)) | UInt64(uint32(index + 4)) << 32
    }
}
