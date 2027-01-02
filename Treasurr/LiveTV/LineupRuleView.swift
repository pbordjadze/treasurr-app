import SwiftUI
import TreasurrKit

/// One rule: what it picks (with previews), a replacement when it picks
/// nothing, its guide id, and Remove. Edits give the rule a new id, so the
/// screen follows the rule each edit returns.
struct LineupRuleView: View {
    let model: LiveTVModel

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var id: String
    @State private var guide: String
    @State private var preview: ChannelPreviewTarget?
    @State private var confirmRemove = false
    @FocusState private var editingGuide: Bool

    init(rule: LineupRule, model: LiveTVModel) {
        self.model = model
        _id = State(initialValue: rule.id)
        _guide = State(initialValue: rule.epg ?? "")
    }

    private var canEdit: Bool {
        app.session?.device.scopes.contains("admin") ?? false
    }

    var body: some View {
        Group {
            if let rule = model.rule(id: id) {
                content(rule)
            } else {
                ContentUnavailableView(
                    "This rule changed", systemImage: "tv.slash",
                    description: Text("It was edited or removed. Go back to see the lineup as it is now."))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refresh(app) }
        .sheet(item: $preview) { target in
            ChannelPreviewSheet(target: target, model: model)
        }
        .outcomeToast(model.outcome)
    }

    private func content(_ rule: LineupRule) -> some View {
        LookList {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(rule.title)
                        .font(.look(.title3))
                    status(rule)
                }
                .padding(.vertical, 4)
            }
            if !rule.matches.isEmpty {
                Section {
                    ForEach(rule.matches) { channel in
                        channelRow(name: channel.name, group: channel.group, streamId: channel.streamId)
                    }
                } header: {
                    ListHeading("Picks")
                } footer: {
                    if rule.count > rule.matches.count {
                        Text("And \(rule.count - rule.matches.count) more.")
                    }
                }
            }
            if canEdit {
                replaceSection(rule)
            }
            if canEdit || !rule.backups.isEmpty {
                backupsSection(rule)
            }
            if canEdit {
                guideSection(rule)
            } else if let epg = rule.epg.nonEmpty {
                ListSection("Guide") {
                    LabeledContent("epg.pw id", value: epg)
                }
            }
            Section {
                Text(rule.pattern)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                if let section = rule.section.nonEmpty {
                    LabeledContent("Section", value: section)
                }
            } header: {
                ListHeading("Rule in selection.txt")
            } footer: {
                if !rule.checked {
                    Text("This rule uses syntax the gateway can't check, so what it picks isn't shown. The box's build still uses it.")
                }
            }
            if canEdit {
                Section {
                    Button(role: .destructive) {
                        confirmRemove = true
                    } label: {
                        Label("Remove from Live TV", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle(rule.title)
        .disabled(model.working.contains(rule.id))
        .confirmationDialog("Remove \(rule.title)?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    if await model.remove(rule, app) { dismiss() }
                }
            }
        } message: {
            Text("It leaves Jellyfin at the next Apply.")
        }
    }

    @ViewBuilder
    private func status(_ rule: LineupRule) -> some View {
        let channel = rule.previewChannel
        if rule.isBroken {
            StateBadge(state: MediaState("Picks nothing from the provider's list", .problem), lineLimit: nil)
        } else if let standIn = rule.standIn {
            StateBadge(state: MediaState("Gone from the provider: \(standIn.title) stands in", .waiting), lineLimit: nil)
        } else if !rule.checked {
            StateBadge(state: MediaState("Can't be checked here", .quiet), lineLimit: nil)
        } else if let channel, model.onJellyfin(channel.streamId) {
            StateBadge(state: MediaState("On Jellyfin", .ready), lineLimit: nil)
        } else {
            StateBadge(state: MediaState("On Jellyfin after Apply", .waiting), lineLimit: nil)
        }
    }

    private func channelRow(name: String, group: String?, streamId: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                if let group = group.nonEmpty {
                    Text(group)
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                }
            }
            Spacer(minLength: 0)
            if model.canPreview, canEdit {
                ChannelPreviewButton(name: name) {
                    preview = ChannelPreviewTarget(streamId: streamId, name: name)
                }
            }
        }
    }

    @ViewBuilder
    private func replaceSection(_ rule: LineupRule) -> some View {
        if rule.isBroken, !rule.suggestions.isEmpty {
            Section {
                ForEach(rule.suggestions) { entry in
                    HStack(spacing: 12) {
                        Button {
                            Task { await replace(rule, with: entry) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if let group = entry.group.nonEmpty {
                                    Text(group)
                                        .font(.footnote)
                                        .foregroundStyle(Look.quiet)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        if model.canPreview {
                            ChannelPreviewButton(name: entry.name) {
                                preview = ChannelPreviewTarget(streamId: entry.id, name: entry.name)
                            }
                        }
                    }
                }
            } header: {
                ListHeading("Did you mean")
            } footer: {
                Text("Tap one to point this rule at it. Its place and guide id stay.")
            }
        }
        if model.lineup?.catalog == true {
            Section {
                NavigationLink {
                    LineupChannelPicker(model: model, initialQuery: rule.isBroken ? (rule.hint ?? "") : "", purpose: .replace) { entry in
                        Task { await replace(rule, with: entry) }
                    }
                } label: {
                    Label(rule.isBroken ? "Search the provider's list" : "Pick another channel", systemImage: "magnifyingglass")
                }
            } footer: {
                if !rule.isBroken {
                    Text("For when the provider renames the channel or a better feed turns up.")
                }
            }
        }
    }

    /// Stand-ins for when the provider drops this channel (gateway D25).
    private func backupsSection(_ rule: LineupRule) -> some View {
        Section {
            ForEach(Array(rule.backups.enumerated()), id: \.offset) { index, backup in
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Look.quiet)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(backup.title)
                            .font(.subheadline.weight(.semibold))
                        backupDetail(rule, index, backup)
                            .font(.footnote)
                    }
                    Spacer(minLength: 0)
                    if model.canPreview, canEdit, let channel = backup.channel {
                        ChannelPreviewButton(name: channel.name) {
                            preview = ChannelPreviewTarget(channel)
                        }
                    }
                }
            }
            .onDelete(perform: canEdit ? { offsets in
                Task { await updated(model.removeBackups(rule, at: offsets, app)) }
            } : nil)
            .onMove(perform: canEdit ? { offsets, destination in
                Task { await updated(model.moveBackups(rule, from: offsets, to: destination, app)) }
            } : nil)
            if canEdit, rule.backups.count < LiveTVModel.maxBackups, model.lineup?.catalog == true {
                NavigationLink {
                    LineupChannelPicker(model: model, initialQuery: "", purpose: .replace) { entry in
                        Task { await updated(model.addBackup(rule, entry, app)) }
                    }
                } label: {
                    Label("Add a backup", systemImage: "plus.circle")
                }
            }
        } header: {
            HStack {
                ListHeading("Backups")
                Spacer()
                if canEdit, rule.backups.count > 1 {
                    EditButton()
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                }
            }
        } footer: {
            Text("If the provider drops or renames this channel, the first backup it still has stands in at the next nightly build or Apply.")
        }
    }

    @ViewBuilder
    private func backupDetail(_ rule: LineupRule, _ index: Int, _ backup: LineupBackup) -> some View {
        if rule.backup == index + 1 {
            Text("Standing in now").foregroundStyle(Look.warn)
        } else if !backup.checked {
            Text("Can't be checked here").foregroundStyle(Look.quiet)
        } else if backup.channel == nil {
            Text("Not in the provider's list now").foregroundStyle(Look.quiet)
        } else if let group = backup.channel?.group.nonEmpty {
            Text(group).foregroundStyle(Look.quiet)
        }
    }

    private func updated(_ rule: LineupRule?) {
        if let rule { id = rule.id }
    }

    private func guideSection(_ rule: LineupRule) -> some View {
        Section {
            HStack {
                TextField("Like 465073", text: $guide)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($editingGuide)
                    .submitLabel(.done)
                    .onSubmit { Task { await saveGuide(rule) } }
                if guide.trimmingCharacters(in: .whitespaces) != (rule.epg ?? "") {
                    Button("Save") {
                        Task { await saveGuide(rule) }
                    }
                    .buttonStyle(.borderless)
                    .font(.subheadline.weight(.semibold))
                }
            }
        } header: {
            ListHeading("Guide")
        } footer: {
            Text("The channel's id on epg.pw, for what's on. Add a feed for other countries, like gb:9265. Empty means no guide.")
        }
    }

    private func replace(_ rule: LineupRule, with entry: ChannelEntry) async {
        if let updated = await model.replace(rule, with: entry, app) {
            id = updated.id
        }
    }

    private func saveGuide(_ rule: LineupRule) async {
        editingGuide = false
        if let updated = await model.setGuide(rule, guide, app) {
            id = updated.id
            guide = updated.epg ?? ""
        }
    }
}

/// A channel to preview.
struct ChannelPreviewTarget: Identifiable, Hashable {
    let streamId: String
    let name: String

    var id: String { streamId }

    init(streamId: String, name: String) {
        self.streamId = streamId
        self.name = name
    }

    init(_ channel: LineupChannel) {
        self.init(streamId: channel.streamId, name: channel.name)
    }
}

/// The small play button on channel rows, with a full-size target so a
/// near miss doesn't open the row instead.
struct ChannelPreviewButton: View {
    let name: String
    let action: () -> Void

    init(name: String, action: @escaping () -> Void) {
        self.name = name
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Preview \(name)")
    }
}
