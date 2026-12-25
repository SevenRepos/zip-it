import UIKit
import UniformTypeIdentifiers

/// Share extension: receives files/photos/videos from any app's share sheet,
/// zips them with the same Zipper the main app uses, then presents the
/// native share sheet with the finished zip.
/// HACK SEAM (removable): no App Group, so extension zips live in temp and
/// do not land in the main app's history. App Store version adds the group.
final class ShareViewController: UIViewController {
    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let stack = UIStackView(arrangedSubviews: [spinner, statusLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        statusLabel.text = "Zipping…"
        statusLabel.font = .preferredFont(forTextStyle: .headline)
        spinner.startAnimating()

        Task { await run() }
    }

    private func run() async {
        do {
            let urls = try await loadAttachments()
            guard !urls.isEmpty else { throw ZipperError.nothingPicked }
            let name = urls.count == 1
                ? urls[0].deletingPathExtension().lastPathComponent
                : "ZipIt-\(urls.count)-items"
            let zip = try await Task.detached(priority: .userInitiated) {
                try Zipper.makeZip(from: urls, name: name.isEmpty ? "Archive" : name)
            }.value
            presentShareSheet(for: zip)
        } catch {
            statusLabel.text = "Could not zip that."
            spinner.stopAnimating()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.extensionContext?.cancelRequest(withError: error)
            }
        }
    }

    private func loadAttachments() async throws -> [URL] {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        var urls: [URL] = []
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
            .appendingPathComponent("ZipItShare-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        for provider in providers {
            guard let typeID = provider.registeredTypeIdentifiers.first else { continue }
            let copied: URL? = try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: typeID) { url, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let url else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let destination = dir.appendingPathComponent(url.lastPathComponent)
                    do {
                        try fm.copyItem(at: url, to: destination)
                        continuation.resume(returning: destination)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
            if let copied { urls.append(copied) }
        }
        return urls
    }

    private func presentShareSheet(for zip: URL) {
        spinner.stopAnimating()
        statusLabel.text = zip.lastPathComponent
        let activity = UIActivityViewController(activityItems: [zip], applicationActivities: nil)
        activity.completionWithItemsHandler = { [weak self] _, _, _, _ in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        if let popover = activity.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(activity, animated: true)
    }
}
