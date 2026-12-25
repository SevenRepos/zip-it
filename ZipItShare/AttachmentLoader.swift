import UIKit
import UniformTypeIdentifiers

/// Turns whatever a source app shares into files on disk. Items load one at
/// a time; a failed one is counted and the rest carry on.
enum AttachmentLoader {
    private struct Unreadable: Error {}

    @MainActor
    static func load(_ providers: [NSItemProvider], into directory: URL,
                     progress: (Int) -> Void) async -> (urls: [URL], failed: Int) {
        var urls: [URL] = []
        var failed = 0
        for (index, provider) in providers.enumerated() {
            if Task.isCancelled { break }
            progress(index)
            if let url = await load(provider, into: directory) {
                urls.append(url)
            } else {
                failed += 1
            }
        }
        return (urls, failed)
    }

    /// Tries the most faithful representation first.
    @MainActor
    private static func load(_ provider: NSItemProvider, into directory: URL) async -> URL? {
        let identifiers = provider.registeredTypeIdentifiers
        func matching(_ test: (UTType) -> Bool) -> [String] {
            identifiers.filter { UTType($0).map(test) ?? false }
        }
        let generic = [UTType.data.identifier, UTType.item.identifier, UTType.content.identifier]
        let concrete = identifiers.filter { identifier in
            guard let type = UTType(identifier) else { return true }
            return !type.conforms(to: .url) && !type.conforms(to: .plainText) && !type.conforms(to: .directory)
        }
        let ordered = concrete.filter { !generic.contains($0) } + concrete.filter { generic.contains($0) }

        // A real file type (photo, video, PDF, voice memo, archive).
        if let first = ordered.first,
           let url = try? await file(provider, first, directory) {
            return url
        }
        // Something that already is a file or folder.
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let url = try? await item(provider, UTType.fileURL.identifier, directory) {
            return url
        }
        for identifier in matching({ $0.conforms(to: .directory) }) {
            if let url = try? await item(provider, identifier, directory) { return url }
        }
        // A web link.
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let url = try? await item(provider, UTType.url.identifier, directory) {
            return url
        }
        // Text, then anything left.
        for identifier in matching({ $0.conforms(to: .plainText) }) + identifiers {
            if let url = try? await file(provider, identifier, directory) { return url }
            if let url = try? await item(provider, identifier, directory) { return url }
        }
        return nil
    }

    private static func file(_ provider: NSItemProvider, _ identifier: String,
                             _ directory: URL) async throws -> URL {
        let suggested = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            // The file only exists inside this callback, so copy it here.
            _ = provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
                continuation.resume(with: Result {
                    guard let url else { throw error ?? Unreadable() }
                    return try copy(url, suggested: suggested, into: directory)
                })
            }
        }
    }

    private static func item(_ provider: NSItemProvider, _ identifier: String,
                             _ directory: URL) async throws -> URL {
        let suggested = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: identifier, options: nil) { value, error in
                continuation.resume(with: Result {
                    guard let value else { throw error ?? Unreadable() }
                    return try write(value, identifier: identifier, suggested: suggested, into: directory)
                })
            }
        }
    }

    private static func destination(_ suggested: String?, fallback: String, ext: String,
                                    in directory: URL) -> URL {
        var name = Naming.sanitize(suggested ?? fallback, fallback: "Item")
        let current = Naming.split(name).ext
        // Keep "report.pdf"; add the extension to "IMG 2.30 pm" style names.
        if !ext.isEmpty, current.lowercased() != ext.lowercased(),
           current.isEmpty || UTType(filenameExtension: current)?.isDeclared != true {
            name += "." + ext
        }
        return Naming.uniqueURL(in: directory, name: name)
    }

    private static func copy(_ source: URL, suggested: String?, into directory: URL) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let isFolder = FileInfo.isDirectory(source)
        let target = destination(suggested, fallback: source.lastPathComponent,
                                 ext: isFolder ? "" : source.pathExtension, in: directory)
        try Zipper.copy(source, to: target)
        return target
    }

    private static func save(_ data: Data, suggested: String?, fallback: String, ext: String,
                             into directory: URL) throws -> URL {
        let target = destination(suggested, fallback: fallback, ext: ext, in: directory)
        try data.write(to: target)
        return target
    }

    private static func write(_ value: NSSecureCoding, identifier: String, suggested: String?,
                              into directory: URL) throws -> URL {
        let type = UTType(identifier)
        if let url = value as? URL {
            if url.isFileURL { return try copy(url, suggested: suggested, into: directory) }
            let plist = try PropertyListSerialization.data(fromPropertyList: ["URL": url.absoluteString],
                                                           format: .xml, options: 0)
            return try save(plist, suggested: suggested, fallback: url.host() ?? "Link", ext: "webloc",
                            into: directory)
        }
        if let text = value as? String {
            return try save(Data(text.utf8), suggested: suggested, fallback: "Text", ext: "txt", into: directory)
        }
        if let text = value as? NSAttributedString {
            return try save(Data(text.string.utf8), suggested: suggested, fallback: "Text", ext: "txt",
                            into: directory)
        }
        if let image = value as? UIImage, let png = image.pngData() {
            return try save(png, suggested: suggested, fallback: "Image", ext: "png", into: directory)
        }
        if let data = value as? Data {
            if type?.conforms(to: .url) == true, let url = URL(dataRepresentation: data, relativeTo: nil) {
                return try write(url as NSURL, identifier: identifier, suggested: suggested, into: directory)
            }
            return try save(data, suggested: suggested, fallback: "Item",
                            ext: type?.preferredFilenameExtension ?? "", into: directory)
        }
        throw Unreadable()
    }
}
