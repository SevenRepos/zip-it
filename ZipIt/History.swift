import Foundation

/// Zip history: finished zips live in Documents/Zips so they survive
/// relaunch and can be re-shared. Share-extension zips do not land here
/// yet (no App Group — removable hack seam, see ShareViewController).
enum ZipHistory {
    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("Zips", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func store(_ zip: URL) -> URL {
        var destination = folder.appendingPathComponent(zip.lastPathComponent)
        var counter = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            let base = zip.deletingPathExtension().lastPathComponent
            destination = folder.appendingPathComponent("\(base)-\(counter).zip")
            counter += 1
        }
        do {
            try FileManager.default.moveItem(at: zip, to: destination)
            return destination
        } catch {
            return zip
        }
    }

    static func all() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "zip" }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return a > b
            }
    }

    static func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func rename(_ url: URL, to newBaseName: String) -> URL {
        let clean = newBaseName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !clean.isEmpty else { return url }
        let destination = url.deletingLastPathComponent()
            .appendingPathComponent("\(clean).zip")
        guard destination != url,
              !FileManager.default.fileExists(atPath: destination.path) else { return url }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        } catch {
            return url
        }
    }
}
