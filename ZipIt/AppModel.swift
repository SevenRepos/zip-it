import Observation
import PhotosUI
import SwiftUI
import UIKit

enum AppMode: String, CaseIterable, Identifiable {
    case zip, unzip

    var id: String { rawValue }
}

@Observable @MainActor
final class AppModel {
    /// What the result card shows.
    struct Outcome {
        let mode: AppMode
        var urls: [URL]
        let detail: String
    }

    struct Problem {
        let title: String
        let message: String
    }

    var mode: AppMode = .zip
    var nameText = ""
    var sheet: SheetRequest?
    var problem: Problem?
    var showSourceDialog = false
    var showFileImporter = false
    var showPhotoPicker = false
    var photoItems: [PhotosPickerItem] = []
    /// Nil when idle.
    private(set) var busyLabel: String?
    private(set) var result: Outcome?
    private(set) var history: [HistoryItem] = []

    /// Files opened from other apps while something else was running.
    private var waiting: [URL] = []
    private var sizeTask: Task<Void, Never>?

    var isBusy: Bool { busyLabel != nil }

    // MARK: - Starting

    func appeared() {
        Task.detached(priority: .background) { Workspace.sweep() }
        refresh()
    }

    func pick() {
        switch mode {
        case .zip: showSourceDialog = true
        case .unzip: showFileImporter = true
        }
    }

    /// Home Screen quick action.
    func startPicker(_ newMode: AppMode) {
        guard !isBusy else { return }
        sheet = nil
        problem = nil
        showSourceDialog = false
        showFileImporter = false
        showPhotoPicker = false
        mode = newMode
        Task {
            await settle()
            pick()
        }
    }

    /// "Open in Zip It" from another app.
    func open(_ url: URL) {
        guard url.isFileURL else { return }
        mode = .unzip
        sheet = nil
        showSourceDialog = false
        showFileImporter = false
        showPhotoPicker = false
        if isBusy {
            waiting.append(url)
        } else {
            unzip([url])
        }
    }

    /// URLs from the file picker: copies in temp, removed when the job ends.
    func imported(_ urls: [URL], mode: AppMode, format: ArchiveFormat) {
        guard !isBusy else {
            Workspace.discardCopies(urls)
            return
        }
        busyLabel = mode == .zip ? "Zipping…" : "Unzipping…"
        Task {
            // Let the picker leave first, so a share sheet or a very fast
            // failure alert is not presented on top of it and lost.
            await settle()
            if urls.isEmpty {
                fail(mode == .zip ? "Could not zip that" : "Could not unzip that",
                     "Nothing came back from Files.")
                finishWork()
            } else if mode == .zip {
                await zip(urls, format: format, failedToLoad: 0)
                Workspace.discardCopies(urls)
                finishWork()
            } else {
                unzip(urls)
            }
        }
    }

    // MARK: - Work

    func zipPhotos(format: ArchiveFormat) {
        let items = photoItems
        guard !items.isEmpty, !isBusy else { return }
        photoItems = []
        busyLabel = "Loading…"
        Task {
            var media: [PickedMedia] = []
            for (index, item) in items.enumerated() {
                busyLabel = "Loading \(index + 1) of \(items.count)"
                if let loaded = try? await item.loadTransferable(type: PickedMedia.self) {
                    media.append(loaded)
                }
            }
            let failed = items.count - media.count
            if media.isEmpty {
                fail("Could not zip that", "None of the \(items.count) picked items could be loaded.")
            } else {
                await zip(media.map(\.url), format: format, failedToLoad: failed)
            }
            media.forEach { $0.discard() }
            finishWork()
        }
    }

    private func zip(_ urls: [URL], format: ArchiveFormat, failedToLoad: Int) async {
        busyLabel = "Zipping…"
        result = nil
        let output = ZipHistory.archives
        do {
            let (archive, size) = try await offMain {
                let archive = try Zipper.makeArchive(from: urls, name: Zipper.defaultName(for: urls),
                                                     format: format, in: output)
                return (archive, FileInfo.size(of: archive))
            }
            let count = "\(urls.count) item\(urls.count == 1 ? "" : "s")"
            show(Outcome(mode: .zip, urls: [archive], detail: "\(count) · \(FileInfo.formatted(size))"))
            AccessibilityNotification.Announcement("Zipped. \(archive.lastPathComponent) is ready.").post()
            if failedToLoad > 0 {
                let noun = failedToLoad == 1 ? "item" : "items"
                fail("Some items were left out",
                     "\(failedToLoad) \(noun) could not be loaded. The others were zipped.")
            } else {
                await autoShare()
            }
        } catch is CancellationError {
        } catch {
            fail("Could not zip that", error.localizedDescription)
        }
    }

    private func unzip(_ urls: [URL]) {
        busyLabel = "Unzipping…"
        result = nil
        let output = ZipHistory.unzipped
        Task {
            var folders: [URL] = []
            var failures: [String] = []
            var files = 0
            var skipped = 0
            var bytes: Int64 = 0
            for (index, url) in urls.enumerated() {
                if urls.count > 1 { busyLabel = "Unzipping \(index + 1) of \(urls.count)" }
                do {
                    let (extracted, size) = try await offMain {
                        let extracted = try Unzipper.extract(url, into: output)
                        return (extracted, FileInfo.size(of: extracted.folder))
                    }
                    folders.append(extracted.folder)
                    files += extracted.fileCount
                    skipped += extracted.skippedCount
                    bytes += size
                    discardInboxCopy(url)
                } catch is CancellationError {
                } catch {
                    failures.append(urls.count == 1
                        ? error.localizedDescription
                        : "\(url.lastPathComponent): \(error.localizedDescription)")
                    discardInboxCopy(url)
                }
            }
            // Picker copies only: history files are not in temp.
            Workspace.discardCopies(urls)
            if !folders.isEmpty {
                var detail = "\(files) file\(files == 1 ? "" : "s") · \(FileInfo.formatted(bytes))"
                if skipped > 0 { detail += " · \(skipped) skipped for safety" }
                show(Outcome(mode: .unzip, urls: folders, detail: detail))
                AccessibilityNotification.Announcement("Unzipped. \(detail).").post()
            }
            if !failures.isEmpty {
                fail(folders.isEmpty ? "Could not unzip that" : "Some archives could not be unzipped",
                     failures.joined(separator: "\n"))
            } else if !folders.isEmpty && waiting.isEmpty {
                await autoShare()
            }
            finishWork()
        }
    }

    /// Files handed over as a copy land in Documents/Inbox; remove that copy.
    private func discardInboxCopy(_ url: URL) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let inbox = documents.appendingPathComponent("Inbox").resolvingSymlinksInPath().path + "/"
        if url.resolvingSymlinksInPath().path.hasPrefix(inbox) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func finishWork() {
        busyLabel = nil
        refresh()
        if !waiting.isEmpty {
            let next = waiting
            waiting = []
            mode = .unzip
            unzip(next)
        }
    }

    // MARK: - Result

    private func show(_ outcome: Outcome) {
        result = outcome
        mode = outcome.mode
        nameText = outcome.urls.first.map { Self.editableName($0) } ?? ""
        refresh()
    }

    private static func editableName(_ url: URL) -> String {
        Naming.baseName(url.lastPathComponent, isDirectory: FileInfo.isDirectory(url))
    }

    /// Lets a picker finish dismissing before the next presentation.
    private func settle() async {
        try? await Task.sleep(nanoseconds: 500_000_000)
    }

    private func autoShare() async {
        await settle()
        if problem == nil { present(.share) }
    }

    func commitRename() {
        guard var outcome = result, outcome.urls.count == 1, sheet == nil else { return }
        let url = outcome.urls[0]
        let renamed = Naming.rename(url, to: nameText)
        nameText = Self.editableName(renamed)
        if renamed != url {
            outcome.urls = [renamed]
            result = outcome
            refresh()
        }
    }

    /// Share or save the current result, with any typed name applied first.
    func present(_ kind: SheetRequest.Kind) {
        commitRename()
        guard let result else { return }
        var urls = result.urls
        if kind == .share && result.mode == .unzip { urls = Unzipper.shareItems(for: urls) }
        sheet = SheetRequest(kind: kind, urls: urls)
    }

    // MARK: - History

    func share(_ item: HistoryItem) {
        let urls = item.isFolder ? Unzipper.shareItems(for: [item.url]) : [item.url]
        sheet = SheetRequest(kind: .share, urls: urls)
    }

    func unzipFromHistory(_ item: HistoryItem) {
        guard !isBusy else { return }
        mode = .unzip
        unzip([item.url])
    }

    func delete(_ item: HistoryItem) {
        // Never pull a file out from under the share sheet or a running job.
        guard sheet == nil, !isBusy else { return }
        ZipHistory.delete(item.url)
        refresh()
    }

    func refresh() {
        var items = ZipHistory.all()
        let known = Dictionary(history.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in items.indices where known[items[index].id]?.date == items[index].date {
            items[index].size = known[items[index].id]?.size
        }
        history = items
        if var outcome = result {
            outcome.urls = outcome.urls.filter { FileManager.default.fileExists(atPath: $0.path) }
            result = outcome.urls.isEmpty ? nil : outcome
        }

        let missing = items.filter { $0.size == nil }.map(\.url)
        sizeTask?.cancel()
        if missing.isEmpty { return }
        sizeTask = Task {
            for url in missing {
                guard let size = try? await offMain({ FileInfo.size(of: url) }), !Task.isCancelled else { return }
                if let index = history.firstIndex(where: { $0.url == url }) { history[index].size = size }
            }
        }
    }

    private func fail(_ title: String, _ message: String) {
        problem = Problem(title: title, message: message)
    }
}
