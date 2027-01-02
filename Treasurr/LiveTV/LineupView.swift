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
            Page {
                if let error = model.error, !app.needsRepair {
                    LookNotice(error.localizedDescription)
                }
                recordings
                if !holds.unavailable {
                    TakeOverSection(model: holds, people: people, canEdit: canEdit)
                }
                LineupApplySection(model: model, canEdit: canEdit)
                if !model.broken.isEmpty {
                    LookSection("Not working") {
                        Text("The provider probably renamed these. Tap one to pick its new name.")
                            .foregroundStyle(Look.quiet)
                        RowsCard(model.broken) { ruleLink($0) }
                    }
                }
                if !requests.open.isEmpty {
                    LookSection("Asked for") {
                        RowsCard(requests.open) { request in
                            NavigationLink {
                                ChannelRequestView(request: request, model: requests)
                            } label: {
                                HStack {
                                    ChannelRequestRow(request: request)
                                    Spacer(minLength: 0)
                                    Chevron()
                                }
                            }
                            .buttonStyle(.press)
                        }
                    }
                }
                ForEach(model.sections) { section in
                    LookSection(section.name.isEmpty ? "Channels" : section.name) {
                        RowsCard(section.rules) { ruleLink($0) }
                    }
                }
                if let lineup = model.lineup {
                    footer(lineup)
                } else if model.unavailable {
                    LookEmpty("Update the gateway", "Managing channels needs a newer treasurr-api on the server.")
                } else if !model.loaded {
                    LoadingPage()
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

    /// Hidden entirely on a gateway without replays.
    @ViewBuilder private var recordings: some View {
        if !replay.unavailable {
            if !replay.recordings.isEmpty {
                ReplaySection(model: replay)
            } else if let error = replay.error, !error.isUnauthorized {
                // Nothing on the phone, and the read failed (being unpaired
                // shows once, in the banner above).
                LookNotice("Recording now: \(error.localizedDescription)")
            }
        }
    }

    private func ruleLink(_ rule: LineupRule) -> some View {
        HStack(spacing: 4) {
            NavigationLink {
                LineupRuleView(rule: rule, model: model)
            } label: {
                LineupRuleRow(rule: rule, onJellyfin: rule.previewChannel.map { model.onJellyfin($0.streamId) } ?? false)
            }
            .buttonStyle(.press)
            if model.canPreview, canEdit, let channel = rule.previewChannel {
                ChannelPreviewButton(name: channel.name) {
                    preview = ChannelPreviewTarget(channel)
                }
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
        .font(.footnote)
        .foregroundStyle(Look.quiet)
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
        if let state = model.applyState, state.isRunning {
            LookSection("Updating Jellyfin") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(state.stepText)
                    }
                    if state.state == .refreshing, let progress = state.progress, progress > 0 {
                        ProgressLine(value: progress / 100)
                    }
                }
                .lookCard()
            }
        } else if model.pending.changed {
            LookSection("Not on Jellyfin yet") { waiting(model.pending) }
        } else if let state = model.applyState, state.state == .failed {
            LookNotice(state.stepText, symbol: "exclamationmark.triangle.fill")
        }
    }

    private func waiting(_ pending: LineupPending) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(pending.adds) { channel in
                change(channel.name, "plus.circle.fill", Look.good)
            }
            ForEach(pending.removes) { channel in
                change(channel.name, "minus.circle.fill", Look.bad)
            }
            if pending.adds.isEmpty, pending.removes.isEmpty {
                Text("Guide ids or rules changed.")
            }
            if !pending.complete {
                Text("Some rules can't be checked here, so this list may be short.")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
            if canEdit, model.canApply {
                Button("Put it on Jellyfin") { Task { await model.apply(app) } }
                    .buttonStyle(.main)
                    .disabled(model.working.contains("apply"))
                Text("Takes a minute or two.")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                    .frame(maxWidth: .infinity)
            }
        }
        .lookCard()
    }

    private func change(_ name: String, _ symbol: String, _ color: Color) -> some View {
        Label {
            Text(name)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(symbol.hasPrefix("plus") ? "Adding" : "Removing") \(name)")
    }
}

/// A rule: the channel it picks (or what it was meant to pick), its group
/// and guide id.
struct LineupRuleRow: View {
    let rule: LineupRule
    let onJellyfin: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.title)
                    .font(.look(.headline))
                    .lineLimit(2)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(rule.isBroken || rule.standIn != nil ? Look.warn : Look.quiet)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if rule.isBroken { Chevron() }
        }
        .frame(minHeight: 44)
    }

    /// What needs doing first ("Not on Jellyfin yet", "No guide"), then the
    /// group, which can be long.
    private var detail: String {
        if rule.isBroken { return "Picks nothing" }
        if !rule.checked { return "Can't be checked here" }
        if rule.standIn != nil { return "Backup standing in" }
        var parts: [String] = []
        if !onJellyfin { parts.append("Not on Jellyfin yet") }
        if rule.epg.nonEmpty == nil { parts.append("No guide") }
        if rule.count > 1 {
            parts.append("\(rule.count) channels")
        } else if let group = rule.matches.first?.group.nonEmpty {
            parts.append(group)
        }
        return parts.joined(separator: " · ")
    }
}
