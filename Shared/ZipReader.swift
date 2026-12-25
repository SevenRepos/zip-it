import Foundation
import zlib

/// Code page 437, the zip specification's legacy name encoding.
enum CP437 {
    private static let high = Array(
        "ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒáíóúñÑªº¿⌐¬½¼¡«»░▒▓│┤╡╢╖╕╣║╗╝╜╛┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀αßΓπΣσµτΦΘΩδ∞φε∩≡±≥≤⌠⌡÷≈°∙·√ⁿ²■\u{a0}"
    )

    static func decode(_ bytes: [UInt8]) -> String {
        String(bytes.map { byte -> Character in
            if byte < 128 || Int(byte) - 128 >= high.count { return Character(UnicodeScalar(byte)) }
            return high[Int(byte) - 128]
        })
    }
}

/// Reads one region of a file in fixed chunks.
private final class RangeSource: ByteSource {
    private let handle: FileHandle
    private var position: UInt64
    private var remaining: UInt64

    init(handle: FileHandle, offset: UInt64, length: UInt64) {
        self.handle = handle
        position = offset
        remaining = length
    }

    func next() throws -> [UInt8] {
        try Task.checkCancellation()
        if remaining == 0 { return [] }
        return try pooled {
            try handle.seek(toOffset: position)
            let want = Int(min(remaining, UInt64(streamChunkSize)))
            guard let data = try handle.read(upToCount: want), !data.isEmpty else { throw ArchiveError.truncated }
            position += UInt64(data.count)
            remaining -= UInt64(data.count)
            return [UInt8](data)
        }
    }
}

/// Zip reader driven by the central directory, with zip64.
final class ZipReader {
    struct Entry {
        var name: String
        var method: Int
        var flags: Int
        var crc: UInt32
        var compressedSize: UInt64
        var size: UInt64
        var offset: UInt64
        var unixMode: Int
        var isDirectory: Bool
        var modified: Date?
    }

    private let handle: FileHandle
    private let fileSize: UInt64
    private(set) var entries: [Entry] = []

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        fileSize = try handle.seekToEnd()
        try readDirectory()
    }

    deinit { try? handle.close() }

    private func bytes(at offset: UInt64, count: Int) throws -> [UInt8] {
        guard count >= 0, offset <= fileSize, UInt64(count) <= fileSize - offset else {
            throw ArchiveError.truncated
        }
        if count == 0 { return [] }
        try handle.seek(toOffset: offset)
        var result: [UInt8] = []
        result.reserveCapacity(count)
        while result.count < count {
            guard let data = try handle.read(upToCount: count - result.count), !data.isEmpty else {
                throw ArchiveError.truncated
            }
            result += [UInt8](data)
        }
        return result
    }

    private static func u16(_ data: [UInt8], _ at: Int) -> Int {
        Int(data[at]) | Int(data[at + 1]) << 8
    }

    private static func u32(_ data: [UInt8], _ at: Int) -> UInt32 {
        UInt32(u16(data, at)) | UInt32(u16(data, at + 2)) << 16
    }

    private static func u64(_ data: [UInt8], _ at: Int) -> UInt64 {
        UInt64(u32(data, at)) | UInt64(u32(data, at + 4)) << 32
    }

    /// Offset of the end of central directory record.
    static func endRecord(in tail: [UInt8]) -> Int? {
        guard tail.count >= 22 else { return nil }
        var fallback: Int?
        var index = tail.count - 22
        while index >= 0 {
            if tail[index] == 0x50 && tail[index + 1] == 0x4b && tail[index + 2] == 5 && tail[index + 3] == 6 {
                let end = index + 22 + u16(tail, index + 20)
                if end == tail.count { return index }
                if end < tail.count && fallback == nil { fallback = index }
            }
            index -= 1
        }
        return fallback
    }

    private func readDirectory() throws {
        let tailLength = Int(min(fileSize, 22 + 65_535))
        let tailStart = fileSize - UInt64(tailLength)
        let tail = try bytes(at: tailStart, count: tailLength)
        guard let found = Self.endRecord(in: tail) else { throw ArchiveError.truncated }
        let endOffset = tailStart + UInt64(found)

        if Self.u16(tail, found + 4) != 0 && Self.u16(tail, found + 4) != 0xffff {
            throw ArchiveError.unsupportedFormat("Multi part zip")
        }
        var count = UInt64(Self.u16(tail, found + 10))
        var directorySize = UInt64(Self.u32(tail, found + 12))
        var directoryOffset = UInt64(Self.u32(tail, found + 16))
        var directoryEnd = endOffset
        var zip64 = false

        if endOffset >= 20 {
            let locator = try bytes(at: endOffset - 20, count: 20)
            if Self.u32(locator, 0) == 0x0706_4b50 {
                var recordOffset = Self.u64(locator, 8)
                var record: [UInt8] = []
                if recordOffset <= fileSize, fileSize - recordOffset >= 56 {
                    record = try bytes(at: recordOffset, count: 56)
                }
                // Data in front of the zip shifts every offset.
                if record.isEmpty || Self.u32(record, 0) != 0x0606_4b50 {
                    guard endOffset >= 76 else { throw ArchiveError.corrupt("bad zip64 record") }
                    recordOffset = endOffset - 76
                    record = try bytes(at: recordOffset, count: 56)
                }
                guard Self.u32(record, 0) == 0x0606_4b50 else { throw ArchiveError.corrupt("bad zip64 record") }
                count = Self.u64(record, 32)
                directorySize = Self.u64(record, 40)
                directoryOffset = Self.u64(record, 48)
                directoryEnd = recordOffset
                zip64 = true
            }
        }

        guard directorySize <= directoryEnd, directoryOffset <= directoryEnd - directorySize else {
            throw ArchiveError.truncated
        }
        let shift = directoryEnd - directorySize - directoryOffset
        guard count <= 200_000 else { throw ArchiveError.failed("This archive holds too many items.") }

        var cursor = shift + directoryOffset
        let limit = cursor + directorySize
        while cursor < limit {
            try Task.checkCancellation()
            if entries.count >= 200_000 { throw ArchiveError.failed("This archive holds too many items.") }
            try pooled {
                guard limit - cursor >= 46 else { throw ArchiveError.corrupt("bad zip directory") }
                let header = try bytes(at: cursor, count: 46)
                guard Self.u32(header, 0) == 0x0201_4b50 else { throw ArchiveError.corrupt("bad zip directory") }
                let nameLength = Self.u16(header, 28)
                let extraLength = Self.u16(header, 30)
                let commentLength = Self.u16(header, 32)
                let total = UInt64(46 + nameLength + extraLength + commentLength)
                guard total <= limit - cursor else { throw ArchiveError.corrupt("bad zip directory") }
                let rawName = try bytes(at: cursor + 46, count: nameLength)
                let extra = try bytes(at: cursor + 46 + UInt64(nameLength), count: extraLength)

                var size = UInt64(Self.u32(header, 24))
                var compressed = UInt64(Self.u32(header, 20))
                var offset = UInt64(Self.u32(header, 42))
                var name = String(bytes: rawName, encoding: .utf8) ?? CP437.decode(rawName)

                var index = 0
                while index + 4 <= extra.count {
                    let id = Self.u16(extra, index)
                    let length = Self.u16(extra, index + 2)
                    guard index + 4 + length <= extra.count else { break }
                    let field = Array(extra[(index + 4)..<(index + 4 + length)])
                    if id == 0x0001 {
                        var at = 0
                        func take() throws -> UInt64 {
                            guard at + 8 <= field.count else { throw ArchiveError.corrupt("bad zip64 field") }
                            defer { at += 8 }
                            return Self.u64(field, at)
                        }
                        if size == 0xffff_ffff { size = try take() }
                        if compressed == 0xffff_ffff { compressed = try take() }
                        if offset == 0xffff_ffff { offset = try take() }
                    } else if id == 0x7075, field.count > 5, field[0] == 1,
                              Self.u32(field, 1) == Self.checksum(0, rawName),
                              let unicode = String(bytes: field[5...], encoding: .utf8) {
                        name = unicode // Info-ZIP unicode path
                    }
                    index += 4 + length
                }

                guard offset <= fileSize - shift, compressed <= fileSize else { throw ArchiveError.truncated }
                guard size < 1 << 50 else { throw ArchiveError.corrupt("impossible size") }
                let madeByUnix = header[5] == 3 || header[5] == 19
                let external = Self.u32(header, 38)
                let mode = madeByUnix ? Int(external >> 16) : 0
                name = name.replacingOccurrences(of: "\\", with: "/")

                entries.append(Entry(
                    name: name,
                    method: Self.u16(header, 10),
                    flags: Self.u16(header, 8),
                    crc: Self.u32(header, 16),
                    compressedSize: compressed,
                    size: size,
                    offset: offset + shift,
                    unixMode: mode,
                    isDirectory: name.hasSuffix("/") || mode & 0o170000 == 0o040000,
                    modified: Self.date(time: Self.u16(header, 12), date: Self.u16(header, 14))
                ))
                cursor += total
            }
        }
        let matches = zip64 ? UInt64(entries.count) == count : entries.count & 0xffff == Int(count)
        guard matches else { throw ArchiveError.corrupt("zip entry count does not match") }
    }

    private static func date(time: Int, date: Int) -> Date? {
        guard date != 0 else { return nil }
        var parts = DateComponents()
        parts.year = 1980 + (date >> 9)
        parts.month = (date >> 5) & 15
        parts.day = date & 31
        parts.hour = time >> 11
        parts.minute = (time >> 5) & 63
        parts.second = (time & 31) * 2
        return Calendar(identifier: .gregorian).date(from: parts)
    }

    static func checksum(_ seed: UInt32, _ data: [UInt8]) -> UInt32 {
        data.withUnsafeBufferPointer { buffer in
            UInt32(truncatingIfNeeded: crc32(uLong(seed), buffer.baseAddress, uInt(buffer.count)))
        }
    }

    func extract(into extraction: Extraction, spaceAt: URL) throws {
        // Fail before writing anything.
        var total: UInt64 = 0
        for entry in entries {
            if entry.flags & 0x41 != 0 || entry.method == 99 { throw ArchiveError.passwordProtected }
            if entry.method != 0 && entry.method != 8 { throw ArchiveError.unsupportedZipMethod(entry.method) }
            let (sum, overflow) = total.addingReportingOverflow(entry.size)
            total = overflow ? .max : sum
        }
        try Disk.require(Int64(clamping: total), at: spaceAt)

        for entry in entries {
            try Task.checkCancellation()
            try pooled {
                let type = entry.unixMode & 0o170000
                if type != 0 && type != 0o100000 && type != 0o040000 {
                    extraction.skip() // symlinks and devices
                } else if entry.isDirectory {
                    try extraction.addDirectory(entry.name)
                } else {
                    try extraction.addFile(entry.name, modified: entry.modified) { sink in
                        try stream(entry, to: sink)
                    }
                }
            }
        }
    }

    private func stream(_ entry: Entry, to sink: ByteSink) throws {
        let header = try bytes(at: entry.offset, count: 30)
        guard Self.u32(header, 0) == 0x0403_4b50 else { throw ArchiveError.corrupt("bad zip entry") }
        let start = entry.offset + 30 + UInt64(Self.u16(header, 26) + Self.u16(header, 28))
        guard start <= fileSize, entry.compressedSize <= fileSize - start else { throw ArchiveError.truncated }

        let raw = RangeSource(handle: handle, offset: start, length: entry.compressedSize)
        let source: ByteSource = entry.method == 8 ? try InflateSource(raw, gzip: false) : raw
        var written: UInt64 = 0
        var crc: UInt32 = 0
        while true {
            let done: Bool = try pooled {
                let part = try source.next()
                if part.isEmpty { return true }
                written += UInt64(part.count)
                if written > entry.size { throw ArchiveError.corrupt("a file is larger than declared") }
                crc = Self.checksum(crc, part)
                try sink(part)
                return false
            }
            if done { break }
        }
        guard written == entry.size else { throw ArchiveError.corrupt("a file is shorter than declared") }
        guard crc == entry.crc else { throw ArchiveError.corrupt("checksum mismatch") }
    }
}
