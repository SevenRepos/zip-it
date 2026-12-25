import SwiftUI
import UIKit

/// A pending system share sheet or Save to Files picker.
struct SheetRequest: Identifiable {
    enum Kind {
        case share, save
    }

    let id = UUID()
    let kind: Kind
    let urls: [URL]
}

struct SystemSheet: View {
    let request: SheetRequest
    let close: () -> Void

    var body: some View {
        switch request.kind {
        case .share:
            ActivityView(items: request.urls, close: close)
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        case .save:
            DocumentExporter(urls: request.urls, close: close)
                .ignoresSafeArea()
        }
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [URL]
    let close: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { activity, completed, _, _ in
            // No activity means the sheet itself was closed.
            if completed || activity == nil { close() }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct DocumentExporter: UIViewControllerRepresentable {
    let urls: [URL]
    let close: () -> Void

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let close: () -> Void

        init(close: @escaping () -> Void) {
            self.close = close
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            close()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            close()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(close: close)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
