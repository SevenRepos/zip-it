import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var model = AppModel()
    @AppStorage("archiveFormat") private var format: ArchiveFormat = .zip
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var nameFocused: Bool

    private var screen: some View {
        @Bindable var model = model
        return ScrollView {
            VStack(spacing: 24) {
                Picker("Mode", selection: $model.mode) {
                    Text("Zip").tag(AppMode.zip)
                    Text("Unzip").tag(AppMode.unzip)
                }
                .pickerStyle(.segmented)
                .disabled(model.isBusy)

                hero

                if model.mode == .zip {
                    formatMenu
                }

                if let result = model.result, result.mode == model.mode {
                    resultCard(result)
                }

                if !model.history.isEmpty {
                    historyList
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            mainButton
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
        .navigationTitle("Zip It")
        .onAppear { model.appeared() }
        .onOpenURL { model.open($0) }
        .onChange(of: QuickActions.shared.pending, initial: true) { _, pending in
            guard let pending else { return }
            QuickActions.shared.pending = nil
            model.startPicker(pending)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.refresh() }
        }
        .onChange(of: nameFocused) { _, focused in
            if !focused { model.commitRename() }
        }
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            screen
                .confirmationDialog("What are you zipping?", isPresented: $model.showSourceDialog,
                                    titleVisibility: .visible) {
                    Button("Files or Folders") { model.showFileImporter = true }
                    Button("Photos or Videos") { model.showPhotoPicker = true }
                    Button("Cancel", role: .cancel) {}
                }
                // One picker for both modes. Mode and format are fixed when it opens.
                .sheet(isPresented: $model.showFileImporter) {
                    let mode = model.mode
                    let chosen = format
                    // .item covers every file (Kai, 2026-12-24: pick everything).
                    FilePicker(types: mode == .zip ? [.item, .folder] : [.item]) { urls in
                        model.showFileImporter = false
                        if let urls { model.imported(urls, mode: mode, format: chosen) }
                    }
                    .ignoresSafeArea()
                }
                .photosPicker(
                    isPresented: $model.showPhotoPicker,
                    selection: $model.photoItems,
                    maxSelectionCount: 50,
                    matching: .any(of: [.images, .videos]),
                    preferredItemEncoding: .current
                )
                .onChange(of: model.photoItems) { _, items in
                    if !items.isEmpty { model.zipPhotos(format: format) }
                }
                .sheet(item: $model.sheet) { request in
                    SystemSheet(request: request) { model.sheet = nil }
                }
                .alert(
                    model.problem?.title ?? "",
                    isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
                ) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(model.problem?.message ?? "")
                }
        }
    }

    private var hero: some View {
        VStack(spacing: 16) {
            Image(systemName: "archivebox.fill")
                .font(.system(size: 72))
                .foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text(model.mode == .zip ? "Zip anything" : "Unzip anything")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(model.mode == .zip
                     ? "Pick files, folders, photos or videos. One tap zips them, then share it anywhere or save it to Files."
                     : "Pick zip, tar or Apple archives. One tap unzips them, then share the files or save them to Files.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    private var formatMenu: some View {
        VStack(spacing: 6) {
            Menu {
                Picker("Format", selection: $format) {
                    ForEach(ArchiveFormat.available(inExtension: false)) { option in
                        Text(option.title).tag(option)
                    }
                }
            } label: {
                Label("Format: \(format.title)", systemImage: "chevron.up.chevron.down")
                    .frame(minHeight: 30)
            }
            .buttonStyle(.glass)
            .tint(Color.primary)
            .disabled(model.isBusy)

            Text(format.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var mainButton: some View {
        let title = model.mode == .zip ? "PICK & ZIP" : "PICK & UNZIP"
        let spoken = model.mode == .zip ? "Pick and zip" : "Pick and unzip"
        return Button {
            nameFocused = false
            model.pick()
        } label: {
            HStack(spacing: 10) {
                if let busy = model.busyLabel {
                    ProgressView()
                    Text(busy)
                } else {
                    Image(systemName: model.mode == .zip ? "doc.zipper" : "shippingbox")
                        .accessibilityHidden(true)
                    ScrambleLabel(text: title)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .flexGlow()
        .disabled(model.isBusy)
        .accessibilityLabel(model.busyLabel ?? spoken)
    }

    private func resultCard(_ result: AppModel.Outcome) -> some View {
        @Bindable var model = model
        return VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: result.mode == .zip ? "doc.zipper" : "folder.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if result.urls.count == 1 {
                        TextField("Name", text: $model.nameText)
                            .font(.headline)
                            .textFieldStyle(.plain)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .submitLabel(.done)
                            .focused($nameFocused)
                            .onSubmit { model.commitRename() }
                            .accessibilityLabel("Name")
                    } else {
                        Text("\(result.urls.count) folders")
                            .font(.headline)
                    }
                    Text(result.detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Finished")
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { resultButtons }
                VStack(spacing: 12) { resultButtons }
            }
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
    }

    @ViewBuilder
    private var resultButtons: some View {
        Button {
            nameFocused = false
            model.present(.share)
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.large)

        Button {
            nameFocused = false
            model.present(.save)
        } label: {
            Label("Save to Files", systemImage: "folder")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }

    private var historyList: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            Text("Recent")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(model.history.prefix(20)) { item in
                historyRow(item)
            }
            if model.history.count > 20 {
                Text("Older results are in the Files app under On My iPhone, Zip It.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func historyRow(_ item: HistoryItem) -> some View {
        HStack(spacing: 4) {
            HStack(spacing: 12) {
                Image(systemName: item.isFolder ? "folder.fill" : "doc.zipper")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.url.lastPathComponent)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(item.size.map { FileInfo.formatted($0) } ?? "Sizing…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 8)

            if !item.isFolder {
                rowButton("shippingbox", "Unzip \(item.url.lastPathComponent)") {
                    model.unzipFromHistory(item)
                }
                .disabled(model.isBusy)
            }
            rowButton("square.and.arrow.up", "Share \(item.url.lastPathComponent)") {
                model.share(item)
            }
            rowButton("trash", "Delete \(item.url.lastPathComponent)", role: .destructive) {
                model.delete(item)
            }
            .disabled(model.isBusy)
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
    }

    private func rowButton(_ symbol: String, _ label: String, role: ButtonRole? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Image(systemName: symbol)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .tint(role == .destructive ? Color.red : Color.primary)
        .accessibilityLabel(label)
    }
}
