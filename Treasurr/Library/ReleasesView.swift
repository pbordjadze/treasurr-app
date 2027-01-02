import SwiftUI
import TreasurrKit

/// Picking a release by hand: what the indexers have, with why Radarr or Sonarr
/// wouldn't take it, sorted and filtered.
struct ReleasesView: View {
    @Environment(AppModel.self) private var app
    @State private var model: ReleasesModel
    @State private var open: ArrRelease?
    private let title: String

    init(_ target: ReleaseTarget, title: String) {
        _model = State(initialValue: ReleasesModel(target))
        self.title = title
    }

    var body: some View {
        @Bindable var model = model
        LookList {
            if model.searching {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Asking the indexers. This can take a minute.")
                            .font(.subheadline)
                            .foregroundStyle(Look.quiet)
                    }
                }
            }
            if let problem = model.problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(Look.quiet)
                    Button("Try again") { Task { await model.load(again: true, app) } }
                }
            }
            Section {
                ForEach(model.visible) { release in
                    Button {
                        open = release
                    } label: {
                        ReleaseRow(release: release, grabbed: model.grabbed.contains(release.id))
                    }
                    .buttonStyle(.plain)
                }
                if model.loaded, model.releases.isEmpty, !model.searching {
                    Text("The indexers have nothing for it.")
                        .foregroundStyle(Look.quiet)
                }
            } header: {
                if model.loaded, !model.releases.isEmpty {
                    Text(model.visible.count == model.releases.count
                        ? "\(model.releases.count) releases" : "\(model.visible.count) of \(model.releases.count) releases")
                }
            } footer: {
                if model.choices.isFiltered, model.visible.count < model.releases.count {
                    Button("Clear filters") { model.choices.clearFilters() }
                        .font(.footnote)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.search, prompt: "Filter by name")
        .autocorrectionDisabled()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ReleaseMenu(model: model)
            }
        }
        .refreshable { await model.load(again: true, app) }
        .task {
            // Not again when coming back from a release's page.
            guard !model.loaded else { return }
            await model.load(app)
        }
        .sheet(item: $open) { release in
            ReleaseSheet(release: release, model: model)
        }
        .outcomeToast(model.outcome)
    }
}

private struct ReleaseMenu: View {
    let model: ReleasesModel

    init(model: ReleasesModel) {
        self.model = model
    }

    var body: some View {
        @Bindable var model = model
        Menu {
            Picker(selection: $model.choices.order) {
                ForEach(ReleaseChoices.Order.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
            } label: {
                Label("Sort by", systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)
            Toggle("Reverse the order", isOn: $model.choices.reversed)
            Section {
                Toggle("Approved only", isOn: $model.choices.approvedOnly)
                Toggle("Freeleech only", isOn: $model.choices.freeleechOnly)
                if case .movie = model.target {} else {
                    Picker(selection: $model.choices.pack) {
                        ForEach(ReleaseChoices.Pack.allCases) { Text($0.label).tag($0) }
                    } label: {
                        Label("Episodes or seasons", systemImage: "shippingbox")
                    }
                    .pickerStyle(.menu)
                }
                choice("Quality", "slider.horizontal.3", $model.choices.quality, model.values { [$0.quality] })
                choice("Indexer", "building.2", $model.choices.indexer, model.values { [$0.indexer] })
                choice("Language", "waveform", $model.choices.language, model.values { $0.languages })
                choice("Format", "person.badge.plus", $model.choices.format, model.values { $0.formats })
                choice("Group", "person.2", $model.choices.group, model.values { $0.group.map { [$0] } ?? [] })
                choice("Protocol", "point.3.connected.trianglepath.dotted", $model.choices.protocol, model.values { [$0.protocol] })
            }
            if model.choices.isFiltered {
                Button(role: .destructive) {
                    model.choices.clearFilters()
                } label: {
                    Label("Clear filters", systemImage: "xmark")
                }
            }
        } label: {
            Image(systemName: model.choices.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("Sort and filter")
    }

    /// Only when there's something to choose between.
    @ViewBuilder
    private func choice(_ label: String, _ symbol: String, _ selection: Binding<String?>, _ values: [String]) -> some View {
        if values.count > 1 {
            Picker(selection: selection) {
                Text("Any").tag(String?.none)
                ForEach(values, id: \.self) { Text($0).tag(Optional($0)) }
            } label: {
                Label(label, systemImage: symbol)
            }
            .pickerStyle(.menu)
        }
    }
}

private struct ReleaseRow: View {
    let release: ArrRelease
    let grabbed: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: grabbed ? "checkmark.circle.fill" : release.rejected ? "exclamationmark.triangle.fill" : "circle")
                .foregroundStyle(grabbed ? Look.good : release.rejected ? Look.warn : Look.quiet)
                .font(.footnote)
                .padding(.top, 2)
                .accessibilityLabel(grabbed ? "Downloading" : release.rejected ? "Not recommended" : "Approved")
            VStack(alignment: .leading, spacing: 4) {
                Text(release.title)
                    .font(.footnote.weight(.medium))
                    .lineLimit(3)
                Text([release.quality, release.coverage, Format.bytes(release.size), release.ageLabel].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                HStack(spacing: 8) {
                    Text(release.indexer)
                    if release.isTorrent, let seeders = release.seeders {
                        Label("\(seeders)", systemImage: "arrow.up")
                            .foregroundStyle(seeders == 0 ? Look.bad : seeders < 5 ? Look.warn : Look.good)
                            .accessibilityLabel("\(seeders) seeders")
                    }
                    if release.isFreeleech {
                        Text("Freeleech").foregroundStyle(Look.accent)
                    }
                    if release.score != 0 {
                        Text(ArrScore.label(release.score))
                    }
                }
                .font(.caption)
                .foregroundStyle(Look.quiet)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct ReleaseSheet: View {
    let release: ArrRelease
    let model: ReleasesModel

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    init(release: ArrRelease, model: ReleasesModel) {
        self.release = release
        self.model = model
    }

    private var grabbed: Bool { model.grabbed.contains(release.id) }

    var body: some View {
        NavigationStack {
            LookList {
                Section {
                    Text(release.title)
                        .font(.subheadline.weight(.semibold))
                        .textSelection(.enabled)
                    Button {
                        Task {
                            if await model.grab(release, app) { dismiss() }
                        }
                    } label: {
                        HStack {
                            if model.grabbing == release.id {
                                ProgressView()
                            } else {
                                Label(
                                    grabbed ? "Downloading" : release.rejected ? "Download anyway" : "Download",
                                    systemImage: grabbed ? "checkmark" : "arrow.down.circle.fill")
                            }
                        }
                    }
                    .disabled(model.grabbing != nil || grabbed || !release.allowed)
                    if let link = release.webLink {
                        Link(destination: link) {
                            Label("Open its page", systemImage: "arrow.up.right.square")
                        }
                    }
                }
                if !release.rejections.isEmpty {
                    ListSection("Why it was passed over") {
                        ForEach(release.rejections, id: \.self) {
                            Label($0, systemImage: "exclamationmark.triangle")
                                .font(.subheadline)
                                .foregroundStyle(Look.warn)
                        }
                    }
                }
                Section {
                    DetailRow("Quality", release.quality)
                    DetailRow("Covers", release.coverage)
                    DetailRow("Size", Format.bytes(release.size))
                    DetailRow("Age", release.ageLabel)
                    DetailRow("Languages", release.languages.joined(separator: ", "))
                    DetailRow("Group", release.group)
                    DetailRow("Version", release.proper ? "Proper" : release.repack ? "Repack" : nil)
                    DetailRow("Formats", release.formats.joined(separator: ", "))
                    DetailRow("Score", release.formats.isEmpty ? nil : ArrScore.label(release.score))
                }
                Section {
                    DetailRow("Indexer", release.indexer)
                    DetailRow("Protocol", release.isTorrent ? "Torrent" : "Usenet")
                    DetailRow("Seeders", release.seeders.map(String.init))
                    DetailRow("Leechers", release.leechers.map(String.init))
                    DetailRow("Flags", release.flagNames.joined(separator: ", "))
                }
            }
            .navigationTitle("Release")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .outcomeToast(model.outcome)
        }
        .presentationDetents([.medium, .large])
    }
}
