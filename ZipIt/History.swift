import Foundation

/// One finished result: an archive in Documents/Zips or an unzipped folder
/// in Documents/Unzipped.
struct HistoryItem: Identifiable, Equatable {
    let url: URL
    let isFolder: Bool
    let date: Date
    var size: Int64?

    var id: String { url.path }
}

/// Results live in Documents so they survive relaunch and show up in Files
/// under On My iPhone. Share extension results do not land here (no App
/// Group: removable hack seam, see ShareViewController).
enum ZipHistory {
    static var archives: URL { folder("Zips") }
    static var unzipped: URL { folder("Unzipped") }

    private static func folder(_ name: String) -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Newest first. Sizes are filled in later, off the main thread.
    static func all() -> [HistoryItem] {
        var items: [HistoryItem] = []
        for directory in [archives, unzipped] {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                options: .skipsHiddenFiles
            )) ?? []
            for url in urls {
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
                items.append(HistoryItem(url: url,
                                         isFolder: values?.isDirectory ?? false,
                                         date: values?.contentModificationDate ?? .distantPast,
                                         size: nil))
            }
        }
        return items.sorted { $0.date > $1.date }
    }

    static func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
