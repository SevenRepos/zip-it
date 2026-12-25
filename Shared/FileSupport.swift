import Foundation

/// Fixed buffer size for every streaming loop.
let streamChunkSize = 128 * 1024

/// Drains autoreleased Foundation buffers inside long loops.
@inline(__always)
func pooled<T>(_ body: () throws -> T) rethrows -> T {
    #if canImport(ObjectiveC)
    return try autoreleasepool(invoking: body)
    #else
    return try body()
    #endif
}

/// Runs blocking work off the main thread and forwards cancellation to it.
func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    let work = Task.detached(priority: .userInitiated) { try body() }
    return try await withTaskCancellationHandler {
        try await work.value
    } onCancel: {
        work.cancel()
    }
}

/// Pull side of a stream. An empty array means end of stream.
protocol ByteSource: AnyObject {
    func next() throws -> [UInt8]
}

typealias ByteSink = ([UInt8]) throws -> Void

final class FileSource: ByteSource {
    private let handle: FileHandle

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
    }

    deinit { try? handle.close() }

    func next() throws -> [UInt8] {
        try Task.checkCancellation()
        return try pooled {
            guard let data = try handle.read(upToCount: streamChunkSize) else { return [] }
            return [UInt8](data)
        }
    }
}

/// Buffered reader over any ByteSource, for block oriented formats.
final class StreamReader {
    private let source: ByteSource
    private var buffer: [UInt8] = []
    private var offset = 0

    init(_ source: ByteSource) {
        self.source = source
    }

    /// Up to `limit` bytes; empty only at end of stream.
    func read(upTo limit: Int) throws -> [UInt8] {
        if offset == buffer.count {
            buffer = try source.next()
            offset = 0
        }
        let count = min(limit, buffer.count - offset)
        if count <= 0 { return [] }
        defer { offset += count }
        if offset == 0 && count == buffer.count { return buffer }
        return Array(buffer[offset..<offset + count])
    }

    /// Exactly `count` bytes, or fewer only when the stream ends.
    func readFully(_ count: Int) throws -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(count)
        while result.count < count {
            let part = try read(upTo: count - result.count)
            if part.isEmpty { break }
            result += part
        }
        return result
    }

    /// Streams exactly `count` bytes into `sink`.
    func forward(_ count: UInt64, to sink: ByteSink) throws {
        var remaining = count
        while remaining > 0 {
            try pooled {
                let part = try read(upTo: Int(min(remaining, UInt64(streamChunkSize))))
                if part.isEmpty { throw ArchiveError.truncated }
                remaining -= UInt64(part.count)
                try sink(part)
            }
        }
    }
}

/// Buffered output file.
final class OutputFile {
    private let handle: FileHandle

    init(path: String) throws {
        guard FileManager.default.createFile(atPath: path, contents: nil),
              let handle = FileHandle(forWritingAtPath: path) else {
            throw ArchiveError.failed("A file could not be created.")
        }
        self.handle = handle
    }

    deinit { try? handle.close() }

    func write(_ bytes: [UInt8]) throws {
        if bytes.isEmpty { return }
        do {
            try pooled { try handle.write(contentsOf: Data(bytes)) }
        } catch {
            throw ArchiveError.wrap(error)
        }
    }

    func close() throws {
        try handle.close()
    }
}

enum Disk {
    static let margin: Int64 = 32 * 1024 * 1024
    /// Tests only.
    static var availableOverride: Int64?

    static func available(at url: URL) -> Int64? {
        if let availableOverride { return availableOverride }
        // App Store day: disk space is a "required reason" API, declare it
        // in a privacy manifest.
        #if canImport(Darwin)
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage, capacity > 0 {
            return capacity
        }
        #endif
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: url.path)
        return (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
    }

    static func require(_ bytes: Int64, at url: URL) throws {
        guard let free = available(at: url) else { return }
        if free < margin || bytes > free - margin { throw ArchiveError.notEnoughSpace }
    }
}

/// Re-checks free space while writing output of unknown size (gz, xz).
struct SpaceGuard {
    let url: URL
    private var sinceCheck = Int.max / 2

    init(url: URL) { self.url = url }

    mutating func wrote(_ count: Int) throws {
        sinceCheck += count
        if sinceCheck >= 16 * 1024 * 1024 {
            sinceCheck = 0
            try Disk.require(0, at: url)
        }
    }
}

enum Workspace {
    /// Every temp directory starts with "ZipIt" so the sweep can find it.
    static func make(_ prefix: String = "ZipIt") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Deletes picker copies. Anything that does not resolve to somewhere
    /// inside `temporary` (originals, history) is left alone.
    static func discardCopies(_ urls: [URL],
                              inside temporary: URL = FileManager.default.temporaryDirectory) {
        let root = temporary.resolvingSymlinksInPath().path + "/"
        for url in urls where url.resolvingSymlinksInPath().path.hasPrefix(root) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Removes leftovers from a crash or a killed extension: our own folders,
    /// and what the document picker left in "<bundle>-Inbox".
    static func sweep(olderThan age: TimeInterval = 24 * 60 * 60,
                      in directory: URL = FileManager.default.temporaryDirectory) {
        let fm = FileManager.default
        func removeIfOld(_ url: URL) {
            var newest = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            #if canImport(Darwin)
            // A fresh copy keeps the original's old date; use when it arrived.
            if let added = (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate {
                newest = max(added, newest ?? added)
            }
            #endif
            if let newest, Date().timeIntervalSince(newest) > age {
                try? fm.removeItem(at: url)
            }
        }
        for name in (try? fm.contentsOfDirectory(atPath: directory.path)) ?? [] {
            let url = directory.appendingPathComponent(name)
            if name.hasPrefix("ZipIt") {
                removeIfOld(url)
            } else if name.hasSuffix("-Inbox") {
                for child in (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] {
                    removeIfOld(url.appendingPathComponent(child))
                }
            }
        }
    }
}

enum FileInfo {
    static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }

    /// File size, or the total of everything inside a folder.
    static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        guard isDirectory(url) else {
            let attributes = try? fm.attributesOfItem(atPath: url.path)
            return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }
        var total: Int64 = 0
        guard let walker = fm.enumerator(atPath: url.path) else { return 0 }
        while let _ = walker.nextObject() {
            pooled {
                let attributes = walker.fileAttributes
                if attributes?[.type] as? FileAttributeType == .typeRegular {
                    total &+= (attributes?[.size] as? NSNumber)?.int64Value ?? 0
                }
            }
        }
        return total
    }

    static func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Security scoped, coordinated read, so iCloud items that are not on
    /// the device yet are downloaded first.
    static func coordinatedRead<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #if canImport(Darwin)
        var coordinatorError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
            result = Result { try body(readURL) }
        }
        if let coordinatorError { throw coordinatorError }
        guard let result else { throw ArchiveError.failed("The file could not be read.") }
        return try result.get()
        #else
        return try body(url)
        #endif
    }
}

#if !canImport(Darwin)
// Security scoped bookmarks are Apple only (core tests run on Linux).
extension URL {
    func startAccessingSecurityScopedResource() -> Bool { false }
    func stopAccessingSecurityScopedResource() {}
}
#endif
