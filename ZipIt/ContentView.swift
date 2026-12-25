import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

struct ContentView: View {
    @State private var showSourcePicker = false
    @State private var showFileImporter = false
    @State private var showPhotoPicker = false
    @State private var photoItems: [PhotosPickerItem] = []

    @State private var isZipping = false
    @State private var zipURL: URL?
    @State private var zipItemCount = 0
    @State private var activeSheet: ActiveSheet?
    @State private var errorMessage: String?
    @State private var history: [URL] = []
    @State private var zipName: String = ""

    enum ActiveSheet: Identifiable {
        case share(URL)
        case save(URL)

        var id: String {
            switch self {
            case .share(let url): return "share-\(url.path)"
            case .save(let url): return "save-\(url.path)"
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Spacer()

                Image(systemName: "archivebox.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(.tint)
                    .symbolRenderingMode(.hierarchical)

                VStack(spacing: 8) {
                    Text("Zip anything")
                        .font(.largeTitle.bold())
                    Text("Pick files, folders, photos or videos.\nOne tap zips them, then share it anywhere\nor save it to Files.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if let zipURL {
                    resultCard(zipURL)
                }

                Spacer()

                Button {
                    showSourcePicker = true
                } label: {
                    if isZipping {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Zipping…")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    } else {
                        HStack(spacing: 10) {
                            Image(systemName: "lock.fill")
                            ScrambleLabel(text: zipURL == nil ? "PICK & ZIP" : "ZIP SOMETHING ELSE")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .flexGlow()
                .disabled(isZipping)

                if !history.isEmpty {
                    historyList
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
            .navigationTitle("Zip It")
            .onAppear { history = ZipHistory.all() }
            .confirmationDialog("What are you zipping?", isPresented: $showSourcePicker, titleVisibility: .visible) {
                Button("Files or Folders") { showFileImporter = true }
                Button("Photos or Videos") { showPhotoPicker = true }
                Button("Cancel", role: .cancel) {}
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.data, .item, .folder, .archive], // one setting covers everything (Kai, 2026-12-24)
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    zip(urls)
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .photosPicker(
                isPresented: $showPhotoPicker,
                selection: $photoItems,
                maxSelectionCount: 50,
                matching: .any(of: [.images, .videos])
            )
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                Task { await zipPhotos(items) }
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .share(let url):
                    ActivityView(items: [url])
                case .save(let url):
                    DocumentExporter(url: url)
                }
            }
            .alert("Could not zip that", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    @ViewBuilder
    private func resultCard(_ url: URL) -> some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "doc.zipper")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Name", text: $zipName)
                        .font(.headline)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .onSubmit { applyRename() }
                    Text("\(zipItemCount) item\(zipItemCount == 1 ? "" : "s") · \(Zipper.formattedSize(Zipper.fileSize(of: url)))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }

            HStack(spacing: 12) {
                Button {
                    activeSheet = .share(url)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)

                Button {
                    activeSheet = .save(url)
                } label: {
                    Label("Save to Files", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent zips")
                .font(.headline)
            ForEach(Array(history.prefix(5)), id: \.path) { item in
                HStack(spacing: 12) {
                    Image(systemName: "doc.zipper")
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.lastPathComponent)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text(Zipper.formattedSize(Zipper.fileSize(of: item)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        activeSheet = .share(item)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        ZipHistory.delete(item)
                        history = ZipHistory.all()
                        if zipURL == item { zipURL = nil }
                    } label: {
                        Image(systemName: "trash")
                    }
                }
                .padding(12)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    private func applyRename() {
        guard let zipURL else { return }
        let renamed = ZipHistory.rename(zipURL, to: zipName)
        self.zipURL = renamed
        zipName = renamed.deletingPathExtension().lastPathComponent
        history = ZipHistory.all()
    }

    private func zip(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isZipping = true
        let name = archiveName(for: urls)
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try Zipper.makeZip(from: urls, name: name)
                }.value
                let stored = ZipHistory.store(result)
                zipURL = stored
                zipName = stored.deletingPathExtension().lastPathComponent
                history = ZipHistory.all()
                zipItemCount = urls.count
                isZipping = false
                activeSheet = .share(stored)
            } catch {
                isZipping = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func zipPhotos(_ items: [PhotosPickerItem]) async {
        isZipping = true
        var urls: [URL] = []
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
            .appendingPathComponent("ZipIt-Photos-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        for (index, item) in items.enumerated() {
            if let data = try? await item.loadTransferable(type: Data.self) {
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let url = dir.appendingPathComponent("photo-\(index + 1).\(ext)")
                if (try? data.write(to: url)) != nil {
                    urls.append(url)
                }
            }
        }
        photoItems = []
        isZipping = false
        if urls.isEmpty {
            errorMessage = "Those photos could not be loaded."
        } else {
            zip(urls)
        }
    }

    private func archiveName(for urls: [URL]) -> String {
        if urls.count == 1 {
            let base = urls[0].deletingPathExtension().lastPathComponent
            return base.isEmpty ? "Archive" : base
        }
        return "ZipIt-\(urls.count)-items"
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct DocumentExporter: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
