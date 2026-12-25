import Observation
import SwiftUI
import UniformTypeIdentifiers

@Observable @MainActor
final class ShareModel {
    struct Outcome {
        let urls: [URL]
        let unzipped: Bool
        let detail: String
    }

    enum Phase {
        case loading(String)
        case ready
        case working(String)
        case done(Outcome)
        case failed(String)
    }

    private(set) var phase: Phase = .loading("Receiving…")
    private(set) var items: [URL] = []
    private(set) var failedToLoad = 0
    private(set) var allArchives = false
    /// Documents such as .docx are zips inside, but whoever shares one wants
    /// to zip it. They can still be unzipped, just not as the first choice.
    var unzipFirst: Bool {
        allArchives && items.allSatisfy { url in
            guard let type = UTType(filenameExtension: url.pathExtension) else { return true }
            return type.conforms(to: .archive) || !type.conforms(to: .content)
        }
    }
    var sheet: SheetRequest?

    private let providers: [NSItemProvider]
    /// Completes or cancels the extension request.
    private let complete: (Error?) -> Void
    private var workspace: URL?
    private var task: Task<Void, Never>?
    private var finished = false

    init(providers: [NSItemProvider], complete: @escaping (Error?) -> Void) {
        self.providers = providers
        self.complete = complete
    }

    func load() {
        guard task == nil, !finished else { return }
        task = Task {
            Task.detached(priority: .background) { Workspace.sweep() }
            do {
                let workspace = try Workspace.make("ZipItShare")
                self.workspace = workspace
                let inbox = workspace.appendingPathComponent("in", isDirectory: true)
                try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)

                let total = providers.count
                let loaded = await AttachmentLoader.load(providers, into: inbox) { index in
                    self.phase = .loading("Receiving \(index + 1) of \(total)")
                }
                if Task.isCancelled { return }
                items = loaded.urls
                failedToLoad = loaded.failed
                guard !items.isEmpty else {
                    phase = .failed("Nothing could be received from that app.")
                    return
                }
                let urls = items
                allArchives = try await offMain { urls.allSatisfy { Unzipper.isArchive($0) } }
                phase = .ready
            } catch is CancellationError {
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func zip(format: ArchiveFormat) {
        guard case .ready = phase, let workspace else { return }
        phase = .working("Zipping…")
        let urls = items
        let output = workspace.appendingPathComponent("out", isDirectory: true)
        task = Task {
            do {
                let (archive, size) = try await offMain {
                    let archive = try Zipper.makeArchive(from: urls, name: Zipper.defaultName(for: urls),
                                                         format: format, in: output)
                    return (archive, FileInfo.size(of: archive))
                }
                await finishWork(Outcome(urls: [archive], unzipped: false, detail: FileInfo.formatted(size)))
            } catch is CancellationError {
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func unzip() {
        guard case .ready = phase, let workspace else { return }
        phase = .working("Unzipping…")
        let urls = items
        let output = workspace.appendingPathComponent("out", isDirectory: true)
        task = Task {
            var folders: [URL] = []
            var failures: [String] = []
            var files = 0
            var skipped = 0
            for url in urls {
                if Task.isCancelled { return }
                do {
                    let extracted = try await offMain { try Unzipper.extract(url, into: output) }
                    folders.append(extracted.folder)
                    files += extracted.fileCount
                    skipped += extracted.skippedCount
                } catch is CancellationError {
                    return
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            if folders.isEmpty {
                phase = .failed(failures.joined(separator: "\n"))
                return
            }
            var detail = "\(files) file\(files == 1 ? "" : "s")"
            if skipped > 0 { detail += " · \(skipped) skipped for safety" }
            if !failures.isEmpty { detail += "\n" + failures.joined(separator: "\n") }
            await finishWork(Outcome(urls: folders, unzipped: true, detail: detail))
        }
    }

    private func finishWork(_ outcome: Outcome) async {
        if Task.isCancelled { return }
        phase = .done(outcome)
        AccessibilityNotification.Announcement(outcome.unzipped ? "Unzipped." : "Zipped.").post()
        try? await Task.sleep(nanoseconds: 400_000_000)
        if !Task.isCancelled && !finished { present(.share) }
    }

    func present(_ kind: SheetRequest.Kind) {
        guard case .done(let outcome) = phase else { return }
        var urls = outcome.urls
        if kind == .share && outcome.unzipped { urls = Unzipper.shareItems(for: urls) }
        sheet = SheetRequest(kind: kind, urls: urls)
    }

    func done() {
        close(error: nil)
    }

    func cancel() {
        close(error: CocoaError(.userCancelled))
    }

    /// Completes the request exactly once and removes every temp file.
    private func close(error: Error?) {
        guard !finished else { return }
        finished = true
        task?.cancel()
        if let workspace { Workspace.remove(workspace) }
        complete(error)
    }
}
