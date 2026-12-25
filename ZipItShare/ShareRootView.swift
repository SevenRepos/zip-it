import SwiftUI

struct ShareRootView: View {
    @State private var model: ShareModel
    @AppStorage("archiveFormat") private var format: ArchiveFormat = .zip

    init(model: ShareModel) {
        _model = State(initialValue: model)
    }

    private var formats: [ArchiveFormat] { ArchiveFormat.available(inExtension: true) }
    private var chosenFormat: ArchiveFormat { formats.contains(format) ? format : .zip }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "archivebox.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(.tint)
                        .symbolRenderingMode(.hierarchical)
                        .accessibilityHidden(true)
                    content
                }
                .frame(maxWidth: .infinity)
                .padding(24)
            }
            .safeAreaInset(edge: .bottom) {
                actions
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
            }
            .navigationTitle("Zip It")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.cancel() }
                }
            }
            .onAppear { model.load() }
            .sheet(item: $model.sheet) { request in
                SystemSheet(request: request) { model.sheet = nil }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading(let label), .working(let label):
            ProgressView(label)
                .controlSize(.large)
        case .ready:
            VStack(spacing: 8) {
                Text(model.items.count == 1 ? "1 item received" : "\(model.items.count) items received")
                    .font(.title2.bold())
                ForEach(model.items.prefix(4), id: \.self) { url in
                    Text(url.lastPathComponent)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if model.items.count > 4 {
                    Text("and \(model.items.count - 4) more")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if model.failedToLoad > 0 {
                    Label("\(model.failedToLoad) could not be received", systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                }
            }
            formatMenu
        case .done(let outcome):
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(.green)
                    .accessibilityLabel("Finished")
                Text(outcome.urls.count == 1 ? outcome.urls[0].lastPathComponent : "\(outcome.urls.count) folders")
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text(outcome.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
        }
    }

    private var formatMenu: some View {
        VStack(spacing: 6) {
            Menu {
                Picker("Format", selection: $format) {
                    ForEach(formats) { option in
                        Text(option.title).tag(option)
                    }
                }
            } label: {
                Label("Format: \(chosenFormat.title)", systemImage: "chevron.up.chevron.down")
                    .frame(minHeight: 30)
            }
            .buttonStyle(.glass)
            .tint(Color.primary)

            Text(chosenFormat.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch model.phase {
        case .ready:
            VStack(spacing: 14) {
                if model.unzipFirst {
                    primary("UNZIP", spoken: "Unzip", symbol: "shippingbox") { model.unzip() }
                    secondary("Zip", symbol: "doc.zipper") { model.zip(format: chosenFormat) }
                } else {
                    primary("ZIP IT", spoken: "Zip", symbol: "doc.zipper") { model.zip(format: chosenFormat) }
                    if model.allArchives {
                        secondary("Unzip", symbol: "shippingbox") { model.unzip() }
                    }
                }
            }
        case .done:
            VStack(spacing: 12) {
                Button {
                    model.present(.share)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)

                secondary("Save to Files", symbol: "folder") { model.present(.save) }
                secondary("Done", symbol: "checkmark") { model.done() }
            }
        case .failed:
            secondary("Close", symbol: "xmark") { model.cancel() }
        case .loading, .working:
            EmptyView()
        }
    }

    private func primary(_ title: String, spoken: String, symbol: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .accessibilityHidden(true)
                ScrambleLabel(text: title)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .flexGlow()
        .accessibilityLabel(spoken)
    }

    private func secondary(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }
}
