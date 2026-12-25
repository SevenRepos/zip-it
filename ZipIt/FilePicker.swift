import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// HACK SEAM (removable): the system document picker in copy mode. SwiftUI's
/// .fileImporter opens files in place, which likely fails silently in a
/// re-signed (Feather) app: tapping Open does nothing. On App Store day go
/// back to .fileImporter (open in place) and delete this file, which avoids
/// the extra copy in temp.
struct FilePicker: UIViewControllerRepresentable {
    let types: [UTType]
    /// Nil means the person cancelled.
    let done: ([URL]?) -> Void

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: ([URL]?) -> Void

        init(done: @escaping ([URL]?) -> Void) {
            self.done = done
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            done(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            done(nil)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(done: done)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        // Always on: a folder capable copy picker is reported to crash without it.
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
