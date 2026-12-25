import CoreTransferable
import UniformTypeIdentifiers

/// A photo or video handed over as a file, so a 4K video never sits in
/// memory. Each one is copied into its own temp folder under its own name.
struct PickedMedia: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try PickedMedia(copying: received.file)
        }
        FileRepresentation(importedContentType: .image) { received in
            try PickedMedia(copying: received.file)
        }
    }

    private init(copying file: URL) throws {
        let folder = try Workspace.make("ZipIt-Photo")
        let destination = folder.appendingPathComponent(file.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: file, to: destination)
        } catch {
            Workspace.remove(folder)
            throw error
        }
        url = destination
    }

    func discard() {
        Workspace.remove(url.deletingLastPathComponent())
    }
}
