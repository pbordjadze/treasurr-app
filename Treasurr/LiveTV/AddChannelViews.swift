import SwiftUI
import TreasurrKit

/// A provider channel that can go in the lineup: from a search, or from a
/// family member's request.
struct AddableChannel: Hashable, Identifiable {
    let streamId: String
    let name: String
    let group: String?

    var id: String { streamId }

    init(streamId: String, name: String, group: String?) {
        self.streamId = streamId
        self.name = name
        self.group = group
    }

    init(_ entry: ChannelEntry) {
        self.init(streamId: entry.id, name: entry.name, group: entry.group)
    }
}

/// + on the Live TV tab, or "Add to Live TV" on a request: find the channel
/// (unless it's known), then add it.
struct AddLineupChannelSheet: View {
    let model: LiveTVModel
    let channel: AddableChannel?

    @Environment(\.dismiss) private var dismiss

    init(model: LiveTVModel, channel: AddableChannel?) {
        self.model = model
        self.channel = channel
    }

    var body: some View {
        NavigationStack {
            Group {
                if let channel {
                    AddLineupChannelForm(model: model, channel: channel) { dismiss() }
                } else {
                    LineupChannelPicker(model: model, initialQuery: "", purpose: .add(onAdded: { dismiss() })) { _ in }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// The provider's channels by name: to add one, or to point a rule at it.
struct LineupChannelPicker: View {
    enum Purpose {
        /// Tapping a channel opens the add form; `onAdded` closes the sheet.
        case add(onAdded: () -> Void)
        /// Tapping a channel picks it and goes back.
        case replace
    }

    let model: LiveTVModel
    let initialQuery: String
    let purpose: Purpose
    let onPick: (ChannelEntry) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var preview: ChannelPreviewTarget?
    @State private var started = false

    init(model: LiveTVModel, initialQuery: String, purpose: Purpose, onPick: @escaping (ChannelEntry) -> Void) {
        self.model = model
        self.initialQuery = initialQuery
        self.purpose = purpose
        self.onPick = onPick
    }

    var body: some View {
        @Bindable var model = model
        LookList {
            if let error = model.searchError {
                ErrorRow(error: error)
            } else if model.results.isEmpty, model.searching {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Searching…")
                        .foregroundStyle(Look.quiet)
                }
            } else if model.results.isEmpty, !model.resultsFor.isEmpty {
                Text("Nothing called “\(model.resultsFor)” in the provider's list. Try fewer words.")
                    .foregroundStyle(Look.quiet)
            } else if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("Search the provider's channels by name, like “ESPN” or “UK: BBC”.")
                    .foregroundStyle(Look.quiet)
            }
            ForEach(model.results) { entry in
                row(entry)
            }
        }
        .navigationTitle(isAdding ? "Add a channel" : "Pick a channel")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Channel name")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onAppear {
            // Once: coming back from the add form keeps the search.
            guard !started else { return }
            started = true
            model.query = initialQuery
        }
        .task(id: model.query) {
            // A short pause, so typing doesn't search on every letter.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await model.search(app)
        }
        .sheet(item: $preview) { target in
            ChannelPreviewSheet(target: target, model: model)
        }
    }

    private var isAdding: Bool {
        if case .add = purpose { return true }
        return false
    }

    @ViewBuilder
    private func row(_ entry: ChannelEntry) -> some View {
        switch purpose {
        case .add(let onAdded):
            NavigationLink {
                AddLineupChannelForm(model: model, channel: AddableChannel(entry), onAdded: onAdded)
            } label: {
                label(entry)
            }
        case .replace:
            HStack(spacing: 12) {
                Button {
                    onPick(entry)
                    dismiss()
                } label: {
                    label(entry, preview: false)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.primary)
                previewButton(entry)
            }
        }
    }

    private func label(_ entry: ChannelEntry, preview: Bool = true) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.subheadline.weight(.semibold))
                if let group = entry.group.nonEmpty {
                    Text(group)
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                }
            }
            Spacer(minLength: 0)
            if model.inLineup(entry.id) || entry.onJellyfin {
                Text(model.onJellyfin(entry.id) || entry.onJellyfin ? "On Jellyfin" : "In lineup")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Look.good)
            }
            if preview {
                previewButton(entry)
            }
        }
    }

    @ViewBuilder
    private func previewButton(_ entry: ChannelEntry) -> some View {
        if model.canPreview {
            ChannelPreviewButton(name: entry.name) {
                preview = ChannelPreviewTarget(streamId: entry.id, name: entry.name)
            }
        }
    }
}

/// Adding one channel: a preview to check it's the right one, its guide id,
/// and which section of selection.txt it goes in.
struct AddLineupChannelForm: View {
    let model: LiveTVModel
    let channel: AddableChannel
    let onAdded: () -> Void

    @Environment(AppModel.self) private var app
    @AppStorage("lineupSection") private var section = addedInTreasurrSection
    @State private var guide = ""
    @State private var adding = false
    @State private var preview: ChannelPreviewTarget?

    init(model: LiveTVModel, channel: AddableChannel, onAdded: @escaping () -> Void) {
        self.model = model
        self.channel = channel
        self.onAdded = onAdded
    }

    private var already: Bool { model.inLineup(channel.streamId) }

    var body: some View {
        LookList {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(channel.name)
                        .font(.look(.title3))
                    if let group = channel.group.nonEmpty {
                        Text(group)
                            .font(.subheadline)
                            .foregroundStyle(Look.quiet)
                    }
                }
                .padding(.vertical, 4)
                if model.canPreview {
                    Button {
                        preview = ChannelPreviewTarget(streamId: channel.streamId, name: channel.name)
                    } label: {
                        Label("Preview", systemImage: "play.circle")
                    }
                }
            }
            if already {
                Section {
                    Label("Already in your lineup", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Look.good)
                }
            } else {
                Section {
                    TextField("Like 465073", text: $guide)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    ListHeading("Guide")
                } footer: {
                    Text("Optional: the channel's id on epg.pw, for what's on. Add a feed for other countries, like gb:9265.")
                }
                ListSection("Section") {
                    Picker("Goes in", selection: $section) {
                        ForEach(model.sectionNames, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                }
                Section {
                    Button {
                        Task { await add() }
                    } label: {
                        HStack {
                            Label("Add to Live TV", systemImage: "plus.circle.fill")
                                .font(.headline)
                            Spacer()
                            if adding { ProgressView() }
                        }
                    }
                    .disabled(adding)
                } footer: {
                    Text("It's on Jellyfin after Apply.")
                }
            }
        }
        .navigationTitle("Add a channel")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !model.sectionNames.contains(section) { section = addedInTreasurrSection }
        }
        .sheet(item: $preview) { target in
            ChannelPreviewSheet(target: target, model: model)
        }
        .outcomeToast(model.outcome)
    }

    private func add() async {
        adding = true
        defer { adding = false }
        if await model.add(streamId: channel.streamId, name: channel.name, guide: guide, section: section, app) != nil {
            onAdded()
        }
    }
}
