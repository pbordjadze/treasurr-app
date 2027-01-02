import SwiftUI
import TreasurrKit

/// One download: how it's going, what's wrong with it, and what to do about it.
struct DownloadDetailView: View {
    let model: DownloadsModel
    private let first: DownloadItem

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing = false
    @State private var removing = false

    init(item: DownloadItem, model: DownloadsModel) {
        first = item
        self.model = model
    }

    /// As it is now; the last that was known once it has left the list.
    private var item: DownloadItem { model.items.first { $0.id == first.id } ?? first }
    private var gone: Bool { model.loaded && !model.items.contains { $0.id == first.id } }

    var body: some View {
        Page(spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                DownloadRow(item: item, working: model.working.contains(item.id))
                if gone {
                    Label("It has left the list: done, or taken off.", systemImage: "checkmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(Look.quiet)
                }
            }
            .lookCard()
            if !messages.isEmpty {
                LookSection("What \(item.app.name) says") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(messages, id: \.self) { Text($0).font(.subheadline) }
                    }
                    .lookCard()
                }
            }
            if !gone {
                actions
            }
            if let id = item.movieId {
                LinkCard("Open the movie", symbol: "film") { ArrMovieView(id: id, title: item.title) }
            } else if let id = item.seriesId {
                LinkCard("Open the show", symbol: "tv") { ArrSeriesView(id: id, title: item.title) }
            }
            DetailsCard {
                let record = item.record
                if let release = record.title {
                    Text(release)
                        .font(.footnote)
                        .textSelection(.enabled)
                }
                DetailRow("Quality", record.quality?.name)
                DetailRow("Size", record.size.map { Format.bytes($0) })
                DetailRow("Languages", record.languages.compactMap(\.name).joined(separator: ", "))
                DetailRow("Formats", record.customFormats.compactMap(\.name).joined(separator: ", "))
                DetailRow("Score", record.customFormats.isEmpty ? nil : record.customFormatScore.map(ArrScore.label))
                DetailRow("Indexer", record.indexer?.replacingOccurrences(of: " (Prowlarr)", with: ""))
                DetailRow("Download client", record.downloadClient)
                DetailRow("Done around", record.estimatedCompletionTime.flatMap(GatewayDate.parse)?.formatted(date: .abbreviated, time: .shortened))
                DetailRow("Added", record.added.flatMap(GatewayDate.parse)?.formatted(date: .abbreviated, time: .shortened))
            }
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refresh(app) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: ActivityRefresh.interval)
                guard !Task.isCancelled else { return }
                await model.refresh(app)
            }
        }
        .sheet(isPresented: $importing) {
            ImportView(item: item) { outcome in
                Task { await model.changed(outcome, app) }
            }
        }
        .sheet(isPresented: $removing) {
            RemoveDownloadSheet(item: item, model: model) {
                removing = false
                dismiss()
            }
        }
        .outcomeToast(model.outcome)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if item.needsImport {
                Button("Import by hand") { importing = true }
                    .buttonStyle(.main)
            }
            if item.torrentHash != nil {
                Button(item.isPaused ? "Resume" : "Pause") {
                    Task { await model.togglePause(item, app) }
                }
                .buttonStyle(.quiet)
            }
            Button("Take it off the list…") { removing = true }
                .foregroundStyle(Look.bad)
                .frame(minHeight: 44)
        }
        .disabled(model.working.contains(item.id))
    }

    private var messages: [String] {
        var all: [String] = []
        if let error = item.record.errorMessage, !error.isEmpty { all.append(error) }
        for status in item.record.statusMessages {
            all += status.messages.isEmpty ? [status.title].compactMap { $0 } : status.messages
        }
        var seen: Set<String> = []
        return all.filter { seen.insert($0).inserted }
    }
}

private struct RemoveDownloadSheet: View {
    let item: DownloadItem
    let model: DownloadsModel
    let removed: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var remove = false
    @State private var block = false
    @State private var search = false

    init(item: DownloadItem, model: DownloadsModel, removed: @escaping () -> Void) {
        self.item = item
        self.model = model
        self.removed = removed
    }

    private var working: Bool { model.working.contains(item.id) }

    private var sharedNote: String {
        let others = model.sharing(item).compactMap(\.subtitle).sorted()
        guard !others.isEmpty else { return "" }
        return " It's one download that also holds \(others.formatted(.list(type: .and)))."
    }

    var body: some View {
        NavigationStack {
            LookForm {
                if app.canDelete {
                    Section {
                        Toggle("Delete the download too", isOn: $remove)
                    } footer: {
                        Text(remove
                            ? "Deletes the torrent and what it downloaded, and stops seeding it. What's already in the library stays.\(sharedNote)"
                            : "The torrent stays in qBittorrent; \(item.app.name) just stops following it.")
                    }
                }
                Section {
                    Toggle("Block this release", isOn: $block)
                    if block {
                        Toggle("Look for another one", isOn: $search)
                    }
                } footer: {
                    Text("A blocked release won't be picked again by \(item.app.name) itself.")
                }
                Section {
                    Button(role: .destructive) {
                        Task {
                            if await model.takeOff(item, remove: remove, block: block, search: search, app) { removed() }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if working {
                                ProgressView()
                            } else {
                                Text(remove ? "Delete the download" : "Take it off the list")
                            }
                            Spacer()
                        }
                    }
                    .disabled(working)
                }
            }
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(working)
                }
            }
            .outcomeToast(model.outcome)
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(working)
    }
}

/// Files the Arr couldn't place, to tick and import.
struct ImportView: View {
    let done: (WriteOutcome?) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: ImportModel
    @State private var confirming = false

    init(item: DownloadItem, done: @escaping (WriteOutcome?) -> Void) {
        _model = State(initialValue: ImportModel(item))
        self.done = done
    }

    var body: some View {
        NavigationStack {
            LookList {
                if let error = model.error {
                    Section {
                        ErrorRow(error: error)
                    }
                }
                Section {
                    if !model.loaded, model.error == nil {
                        LoadingRow()
                    } else if model.loaded, model.files.isEmpty {
                        Text("There are no files to import.")
                            .foregroundStyle(Look.quiet)
                    }
                    ForEach(model.files) { file in
                        Button {
                            if model.chosen.contains(file.id) { model.chosen.remove(file.id) } else { model.chosen.insert(file.id) }
                        } label: {
                            ImportRow(file: file, chosen: model.chosen.contains(file.id))
                        }
                        .buttonStyle(.plain)
                        .disabled(!file.ready)
                    }
                } footer: {
                    if model.files.contains(where: { !$0.ready }) {
                        Text("Files that weren't matched to a title can't be imported from here; \(model.item.app.name) itself can match them.")
                    }
                }
            }
            .navigationTitle("Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.working {
                        ProgressView()
                    } else {
                        Button("Import") {
                            if model.replacing > 0 { confirming = true } else { run() }
                        }
                        .disabled(model.chosen.isEmpty)
                    }
                }
            }
            .confirmationDialog(
                model.replacing == 1 ? "Replace the file that's there?" : "Replace \(model.replacing) files that are there?",
                isPresented: $confirming, titleVisibility: .visible
            ) {
                Button("Replace", role: .destructive) { run() }
            } message: {
                Text("The old one is deleted once this is imported.")
            }
            .task { await model.load(app) }
            .outcomeToast(model.outcome)
            .interactiveDismissDisabled(model.working)
        }
    }

    private func run() {
        Task {
            guard await model.importChosen(app) else { return }
            done(model.outcome)
            dismiss()
        }
    }
}

private struct ImportRow: View {
    let file: ArrImportFile
    let chosen: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(chosen ? Look.accent : Look.quiet)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.match ?? "Not matched")
                    .font(.subheadline.weight(.semibold))
                Text(file.name)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                    .lineLimit(2)
                Text([file.quality, Format.bytes(file.size)].joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                if file.replaces {
                    Label("Replaces the file that's there", systemImage: "arrow.triangle.2.circlepath")
                        .font(.footnote)
                        .foregroundStyle(Look.warn)
                }
                ForEach(file.rejections, id: \.self) {
                    Text($0)
                        .font(.caption)
                        .foregroundStyle(Look.warn)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .opacity(file.ready ? 1 : 0.5)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
