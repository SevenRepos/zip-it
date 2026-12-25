import Foundation

enum ZipperError: LocalizedError {
    case nothingPicked
    case zipFailed(String)

    var errorDescription: String? {
        switch self {
        case .nothingPicked:
            return "Nothing was picked."
        case .zipFailed(let message):
            return message
        }
    }
}

enum Zipper {
    /// Copies every picked item into one staging folder, then lets iOS itself
    /// zip that folder (NSFileCoordinator .forUploading). No third-party code.
    static func makeZip(from urls: [URL], name: String) throws -> URL {
        guard !urls.isEmpty else { throw ZipperError.nothingPicked }

        let fm = FileManager.default
        let workDir = fm.temporaryDirectory
            .appendingPathComponent("ZipIt-\(UUID().uuidString)", isDirectory: true)
        let staging = workDir.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            var destination = staging.appendingPathComponent(url.lastPathComponent)
            var counter = 2
            while fm.fileExists(atPath: destination.path) {
                let base = url.deletingPathExtension().lastPathComponent
                let ext = url.pathExtension
                let candidate = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
                destination = staging.appendingPathComponent(candidate)
                counter += 1
            }
            try fm.copyItem(at: url, to: destination)
        }

        let output = workDir.appendingPathComponent("\(name).zip")
        var coordinatorError: NSError?
        var copyError: Error?

        NSFileCoordinator().coordinate(
            readingItemAt: staging,
            options: .forUploading,
            error: &coordinatorError
        ) { zipURL in
            do {
                try fm.copyItem(at: zipURL, to: output)
            } catch {
                copyError = error
            }
        }

        if let coordinatorError {
            throw ZipperError.zipFailed(coordinatorError.localizedDescription)
        }
        if let copyError {
            throw ZipperError.zipFailed(copyError.localizedDescription)
        }
        guard fm.fileExists(atPath: output.path) else {
            throw ZipperError.zipFailed("iOS did not produce a zip file.")
        }
        return output
    }

    static func fileSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    static func formattedSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
