import SwiftUI
import TreasurrKit

/// Live TV (gateway D24): the channel lineup. Recordings in progress first,
/// each with a remote for its Replay channel (A26); then what needs fixing
/// (rules that pick nothing since the provider renamed a channel), changes
/// waiting for Apply, what family asked for, then every channel by section.
/// + adds one from the provider's list; a play button previews any of them.
struct LineupView: View {
    let model: LiveTVModel
    let requests: ChannelRequestsModel
    let replay: ReplayModel

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var holds = LiveHoldsModel()
    @State private var people = FamilyPeopleModel()
    @State private var adding = false
    @State private var preview: ChannelPreviewTarget?
    @State private var removing: LineupRule?

    init(model: LiveTVModel, requests: ChannelRequestsModel, replay: ReplayModel) {
        self.model = model
        self.requests = requests
        self.replay = replay
    }

    /// Edits, Apply and previews need the admin scope.
    private var canEdit: Bool {
        app.session?.device.scopes.contains("admin") ?? false
    }

    var body: some View {
        NavigationStack {
            List {
                if app.needsRepair {
                    ListRepairBanner()
                }
                if let error = model.error, !app.needsRepair {
                    Section {
                        ErrorRow(error: error)
                    }
                }
                // Hidden entirely on a gateway without replays.
                if !replay.unavailable {
                    if !replay.recordings.isEmpty {
                        ReplaySection(model: replay)
                    } else if let error = replay.error {
                        // Nothing on the phone, and the read failed: one quiet
                        // line (being unpaired shows once, in the banner above).
                        if !error.isUnauthorized {
                            Section {
                            } footer: {
                                Label("Recording now: \(error.localizedDescription)", systemImage: "wifi.exclamationmark")
                            }
                        }
                    } else if replay.loaded {
                        Section {
                        } footer: {
                            Text("Nothing is recording. Recordings show here while they run, so you can watch them from the start.")
                        }
                    }
                }
                if !holds.unavailable {
                    TakeOverSection(model: holds, people: people, canEdit: canEdit)
                }
                LineupApplySection(model: model, canEdit: canEdit)
                if !model.broken.isEmpty {
                    Section {
                        ForEach(model.broken) { rule in
                            ruleLink(rule)
                        }
                    } header: {
                        Text("Not working")
                    } footer: {
                        Text("These pick nothing from the provider's list, usually because the provider renamed the channel. Tap one to pick the new name.")
                    }
                }
                if !requests.open.isEmpty {
                    Section("Asked for") {
                        ForEach(requests.open) { request in
                            NavigationLink {
                                ChannelRequestView(request: request, model: requests)
                            } label: {
                                ChannelRequestRow(request: request, iconWidth: 32)
                            }
                        }
                    }
                }
                ForEach(model.sections) { section in
                    Section(section.name.isEmpty ? "Channels" : section.name) {
                        ForEach(section.rules) { rule in
                            ruleLink(rule)
                        }
                    }
                }
                if let lineup = model.lineup {
                    Section {
                    } footer: {
                        footer(lineup)
                    }
                } else if model.unavailable {
                    // Rows, not an overlay, which covered the sections above.
                    Section {
                        ContentUnavailableView(
                            "Update the gateway", systemImage: "antenna.radiowaves.left.and.right.slash",
                            description: Text("Managing channels needs a newer treasurr-api on the server."))
                    }
                } else if !model.loaded {
                    Section {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle("Live TV")
            .noteButton(screen: "livetv")
            .toolbar {
                if canEdit, model.lineup?.catalog == true {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            adding = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("Add a channel")
                    }
                }
            }
            .sheet(isPresented: $adding) {
                AddLineupChannelSheet(model: model, channel: nil)
            }
            .sheet(item: $preview) { target in
                ChannelPreviewSheet(target: target, model: model)
            }
            .confirmationDialog(
                "Remove \(removing?.title ?? "this channel")?", isPresented: removingShown, titleVisibility: .visible,
                presenting: removing
            ) { rule in
                Button("Remove", role: .destructive) {
                    Task { await model.remove(rule, app) }
                }
            } message: { _ in
                Text("It leaves Jellyfin at the next Apply.")
            }
            .refreshable {
                await model.refresh(app)
                await requests.refresh(app)
                await replay.refresh(app)
                await holds.refresh(app)
            }
            .task(id: scenePhase) {
                model.restore()
                guard scenePhase == .active else { return }
                await model.refresh(app)
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                people.restore()
                await people.refresh(app)
                await holds.poll(app)
            }
            .task(id: scenePhase) {
                // Where each Replay channel is, every few seconds while this shows.
                replay.restore()
                guard scenePhase == .active else { return }
                await replay.poll(app)
            }
            .task(id: model.applyRunning) {
                await model.follow(app)
            }
            .outcomeToast(model.outcome)
            .outcomeToast(holds.outcome)
        }
    }

    private var removingShown: Binding<Bool> {
        Binding { removing != nil } set: { if !$0 { removing = nil } }
    }

    private func ruleLink(_ rule: LineupRule) -> some View {
        NavigationLink {
            LineupRuleView(rule: rule, model: model)
        } label: {
            LineupRuleRow(rule: rule, onJellyfin: rule.previewChannel.map { model.onJellyfin($0.streamId) } ?? false) {
                if model.canPreview, canEdit, let channel = rule.previewChannel {
                    ChannelPreviewButton(name: channel.name) {
                        preview = ChannelPreviewTarget(channel)
                    }
                }
            }
        }
        .swipeActions(edge: .trailing) {
            if canEdit {
                // Not role: .destructive, which slides the row away before
                // the question is answered.
                Button {
                    removing = rule
                } label: {
                    Label("Remove", systemImage: "trash")
                }
                .tint(.red)
            }
        }
        .disabled(model.working.contains(rule.id))
    }

    private func footer(_ lineup: Lineup) -> some View {
        VStack(spacing: 4) {
            Text("^[\(lineup.channels.count) channel](inflect: true) on Jellyfin")
            if let built = lineup.built {
                Text("Playlist built \(built.formatted(.relative(presentation: .named))). The box rebuilds it every night.")
            }
            if !lineup.catalog {
                Text("The provider's channel list isn't on the server, so channels can't be checked or added.")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

/// What's waiting for Apply, or Apply's progress.
private struct LineupApplySection: View {
    let model: LiveTVModel
    let canEdit: Bool

    @Environment(AppModel.self) private var app

    var body: some View {
        let pending = model.pending
        if let state = model.applyState, state.isRunning {
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(state.stepText)
                        .font(.subheadline)
                }
                if state.state == .refreshing, let progress = state.progress, progress > 0 {
                    ProgressLine(value: progress / 100)
                }
            } header: {
                Text("Updating Jellyfin")
            }
        } else if pending.changed {
            Section {
                ForEach(pending.adds) { channel in
                    Label {
                        Text(channel.name)
                    } icon: {
                        Image(systemName: "plus.circle.fill").foregroundStyle(.green)
                    }
                }
                ForEach(pending.removes) { channel in
                    Label {
                        Text(channel.name)
                    } icon: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                    }
                }
                if pending.adds.isEmpty, pending.removes.isEmpty {
                    Text("Guide ids or rules changed.")
                        .foregroundStyle(.secondary)
                }
                if canEdit, model.canApply {
                    Button {
                        Task { await model.apply(app) }
                    } label: {
                        Label("Apply to Jellyfin", systemImage: "arrow.triangle.2.circlepath")
                            .font(.headline)
                    }
                    .disabled(model.working.contains("apply"))
                }
            } header: {
                Text("Not on Jellyfin yet")
            } footer: {
                Text(pending.complete
                    ? "Apply builds the playlist on the server (about a minute), then Jellyfin reads it."
                    : "Apply builds the playlist on the server (about a minute), then Jellyfin reads it. Some rules can't be checked here, so this list may be short.")
            }
        } else if let state = model.applyState, state.state == .failed {
            Section {
                Label(state.stepText, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.subheadline)
            } header: {
                Text("Last Apply")
            }
        }
    }
}

/// A rule: the channel it picks (or what it was meant to pick), its group
/// and guide id, and a slot for the preview button.
struct LineupRuleRow<Trailing: View>: View {
    let rule: LineupRule
    let onJellyfin: Bool
    let trailing: Trailing

    init(rule: LineupRule, onJellyfin: Bool, @ViewBuilder trailing: () -> Trailing) {
        self.rule = rule
        self.onJellyfin = onJellyfin
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: rule.isBroken ? "exclamationmark.triangle.fill" : "tv")
                .font(.title3)
                .foregroundStyle(rule.isBroken ? Color.orange : Color.secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(rule.isBroken || rule.standIn != nil ? Color.orange : Color.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, 2)
    }

    /// What needs doing first ("After Apply", "No guide"), then the group,
    /// which can be long.
    private var detail: String {
        if rule.isBroken { return "Picks nothing" }
        if !rule.checked { return "Can't be checked here" }
        if rule.standIn != nil { return "Backup standing in" }
        var parts: [String] = []
        if !onJellyfin { parts.append("After Apply") }
        if rule.epg.nonEmpty == nil { parts.append("No guide") }
        if rule.count > 1 {
            parts.append("\(rule.count) channels")
        } else if let group = rule.matches.first?.group.nonEmpty {
            parts.append(group)
        }
        return parts.joined(separator: " · ")
    }
}
