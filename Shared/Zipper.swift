import Foundation

/// Compression side, shared by the app and the share extension. No third
/// party code.
enum Zipper {
    static func defaultName(for urls: [URL]) -> String {
        guard urls.count == 1, let url = urls.first else { return "ZipIt-\(urls.count)-items" }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return Naming.sanitize(Naming.baseName(url.lastPathComponent, isDirectory: FileInfo.isDirectory(url)))
    }

    /// Stages the picked items in a temp folder, packs that folder, and
    /// moves the result into `outputDirectory`. A single picked folder is
    /// packed as itself; anything else goes inside one folder named `name`.
    static func makeArchive(from urls: [URL], name: String, format: ArchiveFormat,
                            in outputDirectory: URL) throws -> URL {
        guard !urls.isEmpty else { throw ArchiveError.nothingPicked }
        guard format.isSupported else { throw ArchiveError.unavailable(format.title) }

        let fm = FileManager.default
        let work = try Workspace.make()
        defer { Workspace.remove(work) }
        do {
            let clean = Naming.sanitize(name)
            let stage = work.appendingPathComponent("stage", isDirectory: true)
            try fm.createDirectory(at: stage, withIntermediateDirectories: true)

            let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
            let inputBytes = urls.reduce(Int64(0)) { $0 &+ FileInfo.size(of: $1) }
            try Disk.require(inputBytes, at: work)

            let payload: URL
            if urls.count == 1, FileInfo.isDirectory(urls[0]) {
                let folder = urls[0].lastPathComponent
                payload = stage.appendingPathComponent(folder.isEmpty || folder == "/" ? clean : folder,
                                                       isDirectory: true)
                try copy(urls[0], to: payload)
            } else {
                payload = stage.appendingPathComponent(clean, isDirectory: true)
                try fm.createDirectory(at: payload, withIntermediateDirectories: true)
                for url in urls {
                    try Task.checkCancellation()
                    try pooled {
                        let destination = Naming.uniqueURL(in: payload, name: url.lastPathComponent,
                                                           isDirectory: FileInfo.isDirectory(url))
                        try copy(url, to: destination)
                    }
                }
            }

            let fileName = Naming.join(clean, format.fileExtension)
            let output = work.appendingPathComponent(fileName)
            try Disk.require(format == .tar ? inputBytes : 0, at: work)
            try pack(payload, stage: stage, format: format, to: output)

            try Task.checkCancellation()
            try fm.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            let destination = Naming.uniqueURL(in: outputDirectory, name: fileName)
            try fm.moveItem(at: output, to: destination)
            return destination
        } catch {
            throw ArchiveError.wrap(error)
        }
    }

    static func copy(_ source: URL, to destination: URL) throws {
        try FileInfo.coordinatedRead(source) {
            try FileManager.default.copyItem(at: $0, to: destination)
        }
    }

    private static func pack(_ payload: URL, stage: URL, format: ArchiveFormat, to output: URL) throws {
        switch format {
        case .zip:
            try zip(payload, to: output)
        case .tar, .tarGz, .tarXz:
            try tar(payload, format: format, to: output)
        case .appleArchive:
            #if canImport(AppleArchive)
            try AppleArchiveCodec.pack(directory: stage, to: output)
            #else
            throw ArchiveError.unavailable(format.title)
            #endif
        }
    }

    /// iOS zips the folder itself.
    private static func zip(_ folder: URL, to output: URL) throws {
        #if canImport(Darwin)
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading,
                                       error: &coordinatorError) { zipped in
            do {
                try FileManager.default.copyItem(at: zipped, to: output)
            } catch {
                copyError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let copyError { throw copyError }
        guard FileManager.default.fileExists(atPath: output.path) else {
            throw ArchiveError.failed("iOS did not produce a zip file.")
        }
        #else
        throw ArchiveError.unavailable("ZIP creation")
        #endif
    }

    private static func tar(_ payload: URL, format: ArchiveFormat, to output: URL) throws {
        let file = try OutputFile(path: output.path)
        var space = SpaceGuard(url: output.deletingLastPathComponent())
        let save: ByteSink = { bytes in
            try space.wrote(bytes.count)
            try file.write(bytes)
        }
        func write(into sink: @escaping ByteSink) throws {
            let writer = TarWriter(sink: sink)
            try writer.add(path: payload.path, name: payload.lastPathComponent)
            try writer.finish()
        }
        switch format {
        case .tarGz:
            let gzip = try GzipWriter(sink: save)
            try write { try gzip.write($0) }
            try gzip.finish()
        case .tarXz:
            #if canImport(Compression)
            let xz = try XZWriter(sink: save)
            try write { try xz.write($0) }
            try xz.finish()
            #else
            throw ArchiveError.unavailable(format.title)
            #endif
        default:
            try write(into: save)
        }
        try file.close()
    }
}
