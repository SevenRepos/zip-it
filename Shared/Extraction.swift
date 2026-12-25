import Foundation

/// The only path by which archive entries reach the disk. Nothing here can
/// write outside `root`: paths are rebuilt from checked components, and no
/// symlink, hard link or device is ever created.
final class Extraction {
    let root: URL
    private(set) var fileCount = 0
    private(set) var skippedCount = 0
    private var directories: [String: String] = [:]
    private var entryCount = 0

    init(root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func skip() {
        skippedCount += 1
    }

    /// Checked path components, or nil when the entry must not be written.
    private func components(_ path: String) -> [String]? {
        var parts: [String] = []
        for piece in path.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            let part = String(piece)
            if part == "." { continue }
            if part == ".." || part.unicodeScalars.contains("\0") {
                skippedCount += 1
                return nil
            }
            // macOS resource fork clutter.
            if part == "__MACOSX" || part.hasPrefix("._") { return nil }
            if part.utf8.count > 255 {
                let split = Naming.split(part)
                let ext = Naming.truncate(split.ext, bytes: 20)
                parts.append(Naming.join(Naming.truncate(split.base, bytes: 200), ext))
            } else {
                parts.append(part)
            }
        }
        return parts.isEmpty ? nil : parts
    }

    private func directory(_ parts: ArraySlice<String>) throws -> String {
        let fm = FileManager.default
        var path = root.path
        var key = ""
        for part in parts {
            key += "/" + part
            if let known = directories[key] {
                path = known
                continue
            }
            var candidate = path + "/" + part
            var isDirectory: ObjCBool = false
            let exists = fm.fileExists(atPath: candidate, isDirectory: &isDirectory)
            if exists && !isDirectory.boolValue {
                candidate = Naming.uniqueURL(in: URL(fileURLWithPath: path), name: part, isDirectory: true).path
            }
            if !exists || !isDirectory.boolValue {
                try fm.createDirectory(atPath: candidate, withIntermediateDirectories: false)
            }
            directories[key] = candidate
            path = candidate
        }
        return path
    }

    private func countEntry() throws {
        entryCount += 1
        if entryCount > 200_000 { throw ArchiveError.failed("This archive holds too many items.") }
    }

    func addDirectory(_ path: String) throws {
        try countEntry()
        guard let parts = components(path) else { return }
        _ = try directory(parts[...])
    }

    /// Writes one file. `body` receives the sink for its bytes. Unsafe or
    /// junk entries are consumed by `body` but discarded.
    func addFile(_ path: String, modified: Date?, body: (ByteSink) throws -> Void) throws {
        try countEntry()
        guard let parts = components(path), let name = parts.last else {
            try body { _ in }
            return
        }
        let parent = try directory(parts.dropLast())
        let target = Naming.uniqueURL(in: URL(fileURLWithPath: parent), name: name)
        let file = try OutputFile(path: target.path)
        try body { try file.write($0) }
        try file.close()
        if let modified {
            try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: target.path)
        }
        fileCount += 1
    }
}
