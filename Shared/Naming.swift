import Foundation

/// File name rules shared by the app, the share extension and the core.
enum Naming {
    private static let compoundExtensions = ["tar.gz", "tar.xz", "tar.bz2", "tar.zst"]

    /// Splits "x.tar.gz" into ("x", "tar.gz"). Folders have no extension.
    static func split(_ name: String, isDirectory: Bool = false) -> (base: String, ext: String) {
        if isDirectory { return (name, "") }
        let lower = name.lowercased()
        for compound in compoundExtensions where lower.hasSuffix("." + compound) && name.count > compound.count + 1 {
            return (String(name.dropLast(compound.count + 1)), String(name.suffix(compound.count)))
        }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        let ext = String(name[name.index(after: dot)...])
        guard !ext.isEmpty, ext.count <= 16, !ext.contains(" ") else { return (name, "") }
        return (String(name[..<dot]), ext)
    }

    static func baseName(_ name: String, isDirectory: Bool = false) -> String {
        split(name, isDirectory: isDirectory).base
    }

    static func join(_ base: String, _ ext: String) -> String {
        ext.isEmpty ? base : "\(base).\(ext)"
    }

    /// Cuts a string to a UTF-8 byte budget without splitting a character.
    static func truncate(_ text: String, bytes: Int) -> String {
        if text.utf8.count <= bytes { return text }
        var result = ""
        var used = 0
        for character in text {
            used += String(character).utf8.count
            if used > bytes { break }
            result.append(character)
        }
        return result
    }

    /// A safe base name for something Zip It creates.
    static func sanitize(_ name: String, fallback: String = "Archive") -> String {
        var clean = String(String.UnicodeScalarView(name.unicodeScalars.map { scalar in
            (scalar == "/" || scalar == ":" || scalar == "\\" || scalar.value < 32 || scalar.value == 127) ? "-" : scalar
        }))
        clean = clean.trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.hasPrefix(".") { clean.removeFirst() }
        clean = truncate(clean, bytes: 180).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? fallback : clean
    }

    /// Renames a result, keeping its (possibly compound) extension. Returns
    /// the old URL when nothing changed or the move failed.
    static func rename(_ url: URL, to newBaseName: String) -> URL {
        let trimmed = newBaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return url }
        let isDirectory = FileInfo.isDirectory(url)
        let parts = split(url.lastPathComponent, isDirectory: isDirectory)
        var base = sanitize(trimmed, fallback: parts.base)
        // Forgive a typed extension: "photos.zip" stays "photos.zip".
        let suffix = "." + parts.ext.lowercased()
        if !parts.ext.isEmpty, base.lowercased().hasSuffix(suffix), base.count > suffix.count {
            base = String(base.dropLast(suffix.count))
        }
        let name = join(base, parts.ext)
        if name == url.lastPathComponent { return url }

        let fm = FileManager.default
        let folder = url.deletingLastPathComponent()
        do {
            if name.lowercased() == url.lastPathComponent.lowercased() {
                // Case only change on a case insensitive volume.
                let holding = folder.appendingPathComponent(".rename-\(UUID().uuidString)")
                try fm.moveItem(at: url, to: holding)
                let destination = folder.appendingPathComponent(name, isDirectory: isDirectory)
                do {
                    try fm.moveItem(at: holding, to: destination)
                } catch {
                    try? fm.moveItem(at: holding, to: url)
                    throw error
                }
                return destination
            }
            let destination = uniqueURL(in: folder, name: name, isDirectory: isDirectory)
            try fm.moveItem(at: url, to: destination)
            return destination
        } catch {
            return url
        }
    }

    /// The one collision helper: "name", then "name-2", "name-3", keeping
    /// the whole extension.
    static func uniqueURL(in directory: URL, name: String, isDirectory: Bool = false) -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent(name, isDirectory: isDirectory)
        let parts = split(name, isDirectory: isDirectory)
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            let base = truncate(parts.base, bytes: 200)
            candidate = directory.appendingPathComponent(join("\(base)-\(counter)", parts.ext), isDirectory: isDirectory)
            counter += 1
        }
        return candidate
    }
}
