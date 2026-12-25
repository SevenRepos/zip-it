import Foundation

/// Extraction side. Formats are recognized by their first bytes, not their
/// names, so .ipa, .jar, .cbz and .docx open as the zips they are.
enum Unzipper {
    enum Kind: Equatable {
        case zip, tar, gzip, xz
        case appleArchive(compressed: Bool)
    }

    struct Extracted {
        let folder: URL
        let fileCount: Int
        let skippedCount: Int
    }

    /// What to hand the share sheet for unzipped folders: the files
    /// themselves when there are only files and at most 50, else the folders.
    static func shareItems(for folders: [URL]) -> [URL] {
        let fm = FileManager.default
        var files: [URL] = []
        for folder in folders {
            let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names.sorted() {
                let item = folder.appendingPathComponent(name)
                if FileInfo.isDirectory(item) { return folders }
                files.append(item)
                if files.count > 50 { return folders }
            }
        }
        return files.isEmpty ? folders : files
    }

    static func detect(_ url: URL) throws -> Kind {
        if FileInfo.isDirectory(url) { throw ArchiveError.notAnArchive }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = [UInt8](try handle.read(upToCount: 512) ?? Data())
        func starts(_ magic: [UInt8]) -> Bool { head.starts(with: magic) }
        func starts(_ magic: String) -> Bool { head.starts(with: Array(magic.utf8)) }

        if starts([0x50, 0x4b, 3, 4]) || starts([0x50, 0x4b, 5, 6]) || starts([0x50, 0x4b, 7, 8]) { return .zip }
        if starts([0x1f, 0x8b]) { return .gzip }
        if starts([0xfd, 0x37, 0x7a, 0x58, 0x5a, 0x00]) { return .xz }
        if starts("AA01") || starts("YAA1") { return .appleArchive(compressed: false) }
        if starts("pbz") { return .appleArchive(compressed: true) }
        if starts("AEA1") { throw ArchiveError.passwordProtected }
        if starts("Rar!") { throw ArchiveError.unsupportedFormat("RAR") }
        if starts([0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c]) { throw ArchiveError.unsupportedFormat("7z") }
        if starts("BZh") && head.count > 3 && (49...57).contains(head[3]) {
            throw ArchiveError.unsupportedFormat("bzip2")
        }
        if starts([0x28, 0xb5, 0x2f, 0xfd]) { throw ArchiveError.unsupportedFormat("Zstandard") }
        if TarReader.isHeader(head) { return .tar }

        // A zip with something in front of it (self extracting).
        let size = try handle.seekToEnd()
        let tail = min(size, 22 + 65_535)
        if tail >= 22 {
            try handle.seek(toOffset: size - tail)
            if ZipReader.endRecord(in: [UInt8](try handle.read(upToCount: Int(tail)) ?? Data())) != nil { return .zip }
        }
        throw ArchiveError.notAnArchive
    }

    /// True for anything Unzip can say something specific about.
    static func isArchive(_ url: URL) -> Bool {
        do {
            _ = try detect(url)
            return true
        } catch ArchiveError.passwordProtected, ArchiveError.unsupportedFormat {
            return true
        } catch {
            return false
        }
    }

    /// Extracts into a new folder inside `outputDirectory`. Nothing is left
    /// behind on failure.
    static func extract(_ archive: URL, into outputDirectory: URL) throws -> Extracted {
        do {
            return try FileInfo.coordinatedRead(archive) { url in
                let work = try Workspace.make()
                defer { Workspace.remove(work) }
                let extraction = try Extraction(root: work.appendingPathComponent("root", isDirectory: true))
                let name = archive.lastPathComponent
                var folderName = Naming.baseName(name)
                for suffix in [".tgz", ".txz"] where name.lowercased().hasSuffix(suffix) {
                    folderName = String(name.dropLast(suffix.count))
                }
                var links = 0

                let fileSize = FileInfo.size(of: url)
                switch try detect(url) {
                case .zip:
                    try ZipReader(url: url).extract(into: extraction, spaceAt: work)
                case .tar:
                    try Disk.require(fileSize, at: work)
                    try TarReader.extract(StreamReader(FileSource(url: url)), into: extraction, spaceAt: work)
                case .gzip:
                    let open = { try InflateSource(FileSource(url: url), gzip: true) as ByteSource }
                    try compressed(open, name: name, extraction: extraction, work: work, folderName: &folderName)
                case .xz:
                    #if canImport(Compression)
                    let open = { try XZSource(FileSource(url: url)) as ByteSource }
                    try compressed(open, name: name, extraction: extraction, work: work, folderName: &folderName)
                    #else
                    throw ArchiveError.unavailable("XZ")
                    #endif
                case .appleArchive(let isCompressed):
                    #if canImport(AppleArchive)
                    try Disk.require(fileSize, at: work)
                    try AppleArchiveCodec.unpack(url, into: extraction.root, compressed: isCompressed)
                    links = removeLinks(in: extraction.root)
                    #else
                    _ = isCompressed
                    throw ArchiveError.unavailable("Apple Archive")
                    #endif
                }

                let skipped = extraction.skippedCount + links
                let folder = try place(extraction.root, name: folderName, skipped: skipped, in: outputDirectory)
                let files = extraction.fileCount > 0 ? extraction.fileCount : countFiles(in: folder)
                return Extracted(folder: folder, fileCount: files, skippedCount: skipped)
            }
        } catch {
            throw ArchiveError.wrap(error)
        }
    }

    /// A gz or xz stream is either a compressed tar or one compressed file.
    private static func compressed(_ open: () throws -> ByteSource, name: String, extraction: Extraction,
                                   work: URL, folderName: inout String) throws {
        let probe = try StreamReader(open()).readFully(512)
        let lower = name.lowercased()
        let looksTar = [".tar.gz", ".tgz", ".tar.xz", ".txz"].contains { lower.hasSuffix($0) }
        if TarReader.isHeader(probe) || (looksTar && probe.count == 512 && probe.allSatisfy { $0 == 0 }) {
            try TarReader.extract(StreamReader(open()), into: extraction, spaceAt: work)
            return
        }
        let split = Naming.split(name)
        let inner = ["gz", "xz"].contains(split.ext.lowercased()) ? split.base : split.base + " contents"
        folderName = Naming.baseName(inner)
        var space = SpaceGuard(url: work)
        let source = try open()
        try extraction.addFile(inner, modified: nil) { sink in
            while true {
                let done: Bool = try pooled {
                    let part = try source.next()
                    if part.isEmpty { return true }
                    try space.wrote(part.count)
                    try sink(part)
                    return false
                }
                if done { break }
            }
        }
    }

    /// Apple's extractor can create symlinks; Zip It keeps none.
    static func removeLinks(in root: URL) -> Int {
        let fm = FileManager.default
        var links: [String] = []
        if let walker = fm.enumerator(atPath: root.path) {
            while let relative = walker.nextObject() as? String {
                if walker.fileAttributes?[.type] as? FileAttributeType == .typeSymbolicLink {
                    links.append(root.path + "/" + relative)
                }
            }
        }
        links.forEach { try? fm.removeItem(atPath: $0) }
        return links.count
    }

    private static func countFiles(in folder: URL) -> Int {
        var count = 0
        if let walker = FileManager.default.enumerator(atPath: folder.path) {
            while walker.nextObject() != nil {
                if walker.fileAttributes?[.type] as? FileAttributeType == .typeRegular { count += 1 }
            }
        }
        return count
    }

    /// Result layout: a folder named after the archive, unless the archive
    /// already holds exactly one top level folder.
    static func place(_ root: URL, name: String, skipped: Int, in outputDirectory: URL) throws -> URL {
        let fm = FileManager.default
        let items = try fm.contentsOfDirectory(atPath: root.path)
        if items.isEmpty { throw skipped > 0 ? ArchiveError.nothingSafe : ArchiveError.emptyArchive }

        var source = root
        var folderName = Naming.sanitize(name, fallback: "Unzipped")
        if items.count == 1 {
            let only = root.appendingPathComponent(items[0])
            let type = (try? fm.attributesOfItem(atPath: only.path))?[.type] as? FileAttributeType
            if type == .typeDirectory {
                source = only
                folderName = Naming.sanitize(items[0], fallback: folderName)
            }
        }
        try Task.checkCancellation()
        try fm.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let destination = Naming.uniqueURL(in: outputDirectory, name: folderName, isDirectory: true)
        try fm.moveItem(at: source, to: destination)
        // Apple Archive restores old folder dates; history sorts by this one.
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
        return destination
    }
}
