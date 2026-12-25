import Foundation

private let tarBlock = 512

/// Streaming ustar writer with pax records for what ustar cannot hold.
struct TarWriter {
    let sink: ByteSink

    /// Adds a file, folder or symlink (recursively) under `name`.
    func add(path: String, name: String) throws {
        try Task.checkCancellation()
        let fm = FileManager.default
        let attributes = try fm.attributesOfItem(atPath: path)
        let type = attributes[.type] as? FileAttributeType
        let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue
        let date = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let mtime = date.isFinite && date > 0 && date < 8_000_000_000 ? UInt64(date) : 0

        if type == .typeDirectory {
            try header(name: name + "/", mode: mode ?? 0o755, size: 0, mtime: mtime, flag: "5")
            for child in try fm.contentsOfDirectory(atPath: path).sorted() {
                try pooled { try add(path: path + "/" + child, name: name + "/" + child) }
            }
        } else if type == .typeSymbolicLink {
            let link = try fm.destinationOfSymbolicLink(atPath: path)
            try header(name: name, mode: mode ?? 0o755, size: 0, mtime: mtime, flag: "2", link: link)
        } else if type == .typeRegular {
            let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            try header(name: name, mode: mode ?? 0o644, size: size, mtime: mtime, flag: "0")
            let source = try FileSource(url: URL(fileURLWithPath: path))
            var remaining = size
            while remaining > 0 {
                var part = try source.next()
                if part.isEmpty { throw ArchiveError.failed("A file changed while it was being packed.") }
                if UInt64(part.count) > remaining { part = Array(part[0..<Int(remaining)]) }
                remaining -= UInt64(part.count)
                try sink(part)
            }
            try pad(size)
        }
    }

    func finish() throws {
        try sink([UInt8](repeating: 0, count: tarBlock * 2))
    }

    private func pad(_ size: UInt64) throws {
        let extra = Int(size % UInt64(tarBlock))
        if extra > 0 { try sink([UInt8](repeating: 0, count: tarBlock - extra)) }
    }

    private static func record(_ key: String, _ value: String) -> [UInt8] {
        let body = " \(key)=\(value)\n"
        let length = body.utf8.count
        var total = length + String(length).count
        while length + String(total).count != total { total = length + String(total).count }
        return Array("\(total)\(body)".utf8)
    }

    private func header(name: String, mode: Int, size: UInt64, mtime: UInt64,
                        flag: Character, link: String = "") throws {
        let octalLimit: UInt64 = 0o77777777777 // just under 8 GB
        func plain(_ text: String) -> Bool { text.utf8.count <= 100 && text.utf8.allSatisfy { $0 < 128 } }

        var records: [UInt8] = []
        if !plain(name) { records += Self.record("path", name) }
        if !plain(link) { records += Self.record("linkpath", link) }
        if size > octalLimit { records += Self.record("size", String(size)) }
        if !records.isEmpty {
            try sink(Self.block(name: "PaxHeader", mode: 0o644, size: UInt64(records.count), mtime: mtime, flag: "x", link: ""))
            try sink(records)
            try pad(UInt64(records.count))
        }
        try sink(Self.block(name: name, mode: mode, size: size > octalLimit ? 0 : size, mtime: mtime, flag: flag, link: link))
    }

    static func block(name: String, mode: Int, size: UInt64, mtime: UInt64, flag: Character, link: String) -> [UInt8] {
        var block = [UInt8](repeating: 0, count: tarBlock)
        func put(_ text: String, at start: Int, length: Int) {
            for (index, byte) in text.utf8.prefix(length).enumerated() {
                block[start + index] = byte < 128 ? byte : UInt8(ascii: "_")
            }
        }
        func octal(_ value: UInt64, at start: Int, length: Int) {
            let digits = String(value, radix: 8)
            put(String(repeating: "0", count: max(0, length - 1 - digits.count)) + digits, at: start, length: length - 1)
        }
        put(name, at: 0, length: 100)
        octal(UInt64(mode & 0o7777), at: 100, length: 8)
        octal(0, at: 108, length: 8)
        octal(0, at: 116, length: 8)
        octal(size, at: 124, length: 12)
        octal(mtime, at: 136, length: 12)
        put("        ", at: 148, length: 8)
        put(String(flag), at: 156, length: 1)
        put(link, at: 157, length: 100)
        put("ustar", at: 257, length: 5)
        put("00", at: 263, length: 2)
        let sum = block.reduce(0) { $0 + Int($1) }
        octal(UInt64(sum), at: 148, length: 7)
        block[155] = UInt8(ascii: " ")
        return block
    }
}

/// Streaming tar reader: ustar, GNU long names, pax, base-256 sizes.
enum TarReader {
    static func isHeader(_ block: [UInt8]) -> Bool {
        guard block.count >= tarBlock, let stored = number(block[148..<156]) else { return false }
        var unsigned = 0
        var signed = 0
        for index in 0..<tarBlock {
            let byte: UInt8 = (148..<156).contains(index) ? 32 : block[index]
            unsigned += Int(byte)
            signed += Int(Int8(bitPattern: byte))
        }
        return stored == UInt64(unsigned) || (signed >= 0 && stored == UInt64(signed))
    }

    /// Octal text or GNU base-256. Nil when unreadable or absurd.
    private static func number(_ field: ArraySlice<UInt8>) -> UInt64? {
        guard let first = field.first else { return nil }
        var value: UInt64 = 0
        if first & 0x80 != 0 {
            if first & 0x40 != 0 { return nil } // negative
            value = UInt64(first & 0x3f)
            for byte in field.dropFirst() {
                if value >> 48 != 0 { return nil }
                value = value << 8 | UInt64(byte)
            }
            return value
        }
        var seen = false
        for byte in field {
            if byte >= 48 && byte <= 55 {
                if value >> 56 != 0 { return nil }
                value = value << 3 | UInt64(byte - 48)
                seen = true
            } else if byte == 0 || byte == 32 {
                if seen { break }
            } else {
                return nil
            }
        }
        return value
    }

    private static func text(_ field: ArraySlice<UInt8>) -> String {
        let bytes = Array(field.prefix { $0 != 0 })
        return String(bytes: bytes, encoding: .utf8) ?? CP437.decode(bytes)
    }

    private static func paxRecords(_ data: [UInt8]) throws -> [String: String] {
        var result: [String: String] = [:]
        var index = 0
        while index < data.count, data[index] != 0 {
            var length = 0
            var cursor = index
            while cursor < data.count, data[cursor] >= 48, data[cursor] <= 57 {
                length = length * 10 + Int(data[cursor] - 48)
                if length > data.count { throw ArchiveError.corrupt("bad tar header") }
                cursor += 1
            }
            let end = index + length
            guard cursor < data.count, data[cursor] == 32, end <= data.count, end > cursor + 1,
                  data[end - 1] == 10 else { throw ArchiveError.corrupt("bad tar header") }
            let pair = data[(cursor + 1)..<(end - 1)]
            if let equals = pair.firstIndex(of: 61) {
                let key = String(decoding: pair[pair.startIndex..<equals], as: UTF8.self)
                result[key] = String(decoding: pair[(equals + 1)...], as: UTF8.self)
            }
            index = end
        }
        return result
    }

    static func extract(_ reader: StreamReader, into extraction: Extraction, spaceAt: URL) throws {
        var longName: String?
        var pax: [String: String] = [:]
        var space = SpaceGuard(url: spaceAt)

        func padding(_ size: UInt64) throws {
            let extra = size % UInt64(tarBlock)
            if extra > 0 { try reader.forward(UInt64(tarBlock) - extra) { _ in } }
        }

        func metadata(_ size: UInt64) throws -> [UInt8] {
            guard size <= 1 << 20 else { throw ArchiveError.corrupt("oversized tar header") }
            let data = try reader.readFully(Int(size))
            guard data.count == Int(size) else { throw ArchiveError.truncated }
            try padding(size)
            return data
        }

        while true {
            try Task.checkCancellation()
            let done: Bool = try pooled {
                let block = try reader.readFully(tarBlock)
                // A complete tar always ends with a zero block.
                guard block.count == tarBlock else { throw ArchiveError.truncated }
                if block.allSatisfy({ $0 == 0 }) { return true }
                guard isHeader(block), var size = number(block[124..<136]) else {
                    throw ArchiveError.corrupt("bad tar header")
                }
                let flag = block[156]

                switch flag {
                case UInt8(ascii: "L"):
                    longName = text(try metadata(size)[...])
                    return false
                case UInt8(ascii: "K"), UInt8(ascii: "g"):
                    _ = try metadata(size)
                    return false
                case UInt8(ascii: "x"):
                    pax = try paxRecords(try metadata(size))
                    return false
                case UInt8(ascii: "S"):
                    throw ArchiveError.unsupportedFormat("Sparse tar")
                case UInt8(ascii: "M"):
                    throw ArchiveError.unsupportedFormat("Multi part tar")
                default:
                    break
                }
                if pax.keys.contains(where: { $0.hasPrefix("GNU.sparse") }) {
                    throw ArchiveError.unsupportedFormat("Sparse tar")
                }

                var name = text(block[0..<100])
                // The prefix field only exists in POSIX ustar ("ustar\0").
                if block[257..<263].elementsEqual(Array("ustar\0".utf8)) {
                    let prefix = text(block[345..<500])
                    if !prefix.isEmpty { name = prefix + "/" + name }
                }
                if let longName { name = longName }
                if let path = pax["path"] { name = path }
                if let value = pax["size"] {
                    guard let parsed = UInt64(value), parsed < 1 << 60 else {
                        throw ArchiveError.corrupt("bad tar size")
                    }
                    size = parsed
                }
                let seconds = pax["mtime"].flatMap(Double.init) ?? number(block[136..<148]).map(Double.init)
                let modified = seconds.flatMap { $0 > 0 && $0 < 8_000_000_000 ? Date(timeIntervalSince1970: $0) : nil }
                longName = nil
                pax = [:]

                switch flag {
                case UInt8(ascii: "1"), UInt8(ascii: "2"), UInt8(ascii: "3"), UInt8(ascii: "4"), UInt8(ascii: "6"):
                    extraction.skip() // links, devices and pipes are never written
                case UInt8(ascii: "5"):
                    try extraction.addDirectory(name)
                case UInt8(ascii: "V"), UInt8(ascii: "D"):
                    try reader.forward(size) { _ in }
                    try padding(size)
                default:
                    if flag == 0 && name.hasSuffix("/") {
                        try extraction.addDirectory(name)
                    } else {
                        try extraction.addFile(name, modified: modified) { sink in
                            try reader.forward(size) { part in
                                try space.wrote(part.count)
                                try sink(part)
                            }
                        }
                        try padding(size)
                    }
                }
                return false
            }
            if done { break }
        }
        // Drain so a gzip or xz trailer is still verified.
        while !(try reader.read(upTo: streamChunkSize)).isEmpty {}
    }
}
