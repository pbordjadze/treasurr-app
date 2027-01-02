import SwiftUI
import UIKit
import TreasurrKit

/// Requests → Live TV: what family members asked for. Paul answers here and
/// adds channels on the Live TV tab (gateway D21, D24).
struct ChannelRequestsSection: View {
    let model: ChannelRequestsModel
    /// False when the screen already shows an error (offline says it once).
    var showError = true

    var body: some View {
        if !model.unavailable, model.loaded || !model.requests.isEmpty {
            LookSection("TV channels") {
                if let error = model.error, showError {
                    LookNotice(error.localizedDescription)
                }
                if !model.open.isEmpty {
                    RowsCard(model.open) { request in
                        NavigationLink {
                            ChannelRequestView(request: request, model: model)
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
                LinkCard("All channel requests", symbol: "tv") {
                    ChannelRequestsList(model: model)
                }
            }
        }
    }
}

/// Every channel request, with the family page to share and a lookup in the
/// provider's list.
struct ChannelRequestsList: View {
    let model: ChannelRequestsModel

    @Environment(AppModel.self) private var app

    var body: some View {
        LookList {
            if !model.open.isEmpty {
                ListSection("Still to do") {
                    ForEach(model.open) { request in
                        NavigationLink {
                            ChannelRequestView(request: request, model: model)
                        } label: {
                            ChannelRequestRow(request: request)
                        }
                    }
                }
            }
            if !model.closed.isEmpty {
                ListSection("Done") {
                    ForEach(model.closed) { request in
                        NavigationLink {
                            ChannelRequestView(request: request, model: model)
                        } label: {
                            ChannelRequestRow(request: request)
                        }
                    }
                }
            }
            Section {
                if let page = app.session.map(ChannelRequestPage.url) {
                    ShareLink(
                        item: page, subject: Text("Ask for a TV channel"),
                        message: Text("Sign in with your Jellyfin account to ask for a Live TV channel.")
                    ) {
                        Label("Share the request page", systemImage: "square.and.arrow.up")
                    }
                }
                NavigationLink {
                    ChannelSearchView(model: model, initialQuery: "")
                } label: {
                    Label("Look up a channel", systemImage: "magnifyingglass")
                }
            } footer: {
                Text("Family sign in on the request page with their Jellyfin account.")
            }
        }
        .navigationTitle("TV channels")
        .refreshable { await model.refresh(app) }
    }
}

enum ChannelRequestPage {
    /// The family-facing page the gateway serves next to the API, so the
    /// address comes from the pairing rather than the (public) build.
    static func url(_ session: StoredSession) -> URL {
        session.baseURL.appending(path: "tv/")
    }
}

struct ChannelRequestRow: View {
    let request: ChannelRequest
    var iconWidth: CGFloat = 32

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "tv")
                .font(.title3)
                .foregroundStyle(Look.accent)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(request.channel)
                    .font(.look(.headline))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                Text("\(request.userName) · \(request.created.formatted(.relative(presentation: .named)))")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                    .lineLimit(1)
                StateBadge(state: request.status.state)
            }
        }
        .padding(.vertical, 2)
    }
}

/// One request: who asked and why, adding it to the lineup, and the answer.
struct ChannelRequestView: View {
    let id: String
    let model: ChannelRequestsModel

    @Environment(AppModel.self) private var app
    /// The Live TV tab's lineup (missing where there are no tabs).
    @Environment(LiveTVModel.self) private var lineup: LiveTVModel?
    @State private var reply: String
    @State private var copied = false
    @State private var adding: AddableChannel?

    init(request: ChannelRequest, model: ChannelRequestsModel) {
        id = request.id
        self.model = model
        _reply = State(initialValue: request.reply ?? "")
    }

    /// A phone paired without `write` sees requests but can't answer them.
    private var canAnswer: Bool {
        app.session?.device.scopes.contains("write") ?? false
    }

    var body: some View {
        Group {
            if let request = model.request(id: id) {
                content(request)
            } else {
                ContentUnavailableView("This request is gone", systemImage: "tv.slash")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refresh(app) }
        .outcomeToast(model.outcome)
        .sheet(item: $adding) { channel in
            if let lineup {
                AddLineupChannelSheet(model: lineup, channel: channel)
            }
        }
    }

    /// Paul's phone can change the lineup, on a gateway that has the editor.
    private var editableLineup: LiveTVModel? {
        guard let lineup, lineup.lineup?.catalog == true, !lineup.unavailable,
              app.session?.device.scopes.contains("admin") == true
        else { return nil }
        return lineup
    }

    private func content(_ request: ChannelRequest) -> some View {
        LookList {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(request.channel)
                        .font(.look(.title3))
                    StateBadge(state: request.status.state, lineLimit: nil)
                }
                .padding(.vertical, 4)
                LabeledContent("Asked by", value: request.userName)
                LabeledContent("Asked", value: request.created.formatted(.relative(presentation: .named)))
                if let group = request.group.nonEmpty {
                    LabeledContent("Group", value: group)
                }
            }
            if let note = request.note.nonEmpty {
                ListSection("Their note") {
                    Text(note)
                }
            }
            setUp(request)
            if request.status.isOpen && canAnswer {
                answer(request)
            } else if let sent = request.reply.nonEmpty {
                ListSection("Your reply") {
                    Text(sent)
                }
            }
        }
        .navigationTitle(request.channel)
    }

    @ViewBuilder
    private func setUp(_ request: ChannelRequest) -> some View {
        if let streamId = request.streamId, let lineup = editableLineup {
            Section {
                if lineup.inLineup(streamId) {
                    Label(lineup.onJellyfin(streamId) ? "On Jellyfin" : "In the lineup, on Jellyfin after Apply",
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Look.good)
                } else {
                    Button {
                        adding = AddableChannel(streamId: streamId, name: request.channel, group: request.group)
                    } label: {
                        Label("Add to Live TV", systemImage: "plus.circle.fill")
                    }
                }
            } header: {
                ListHeading("Set it up")
            } footer: {
                Text("Once Apply puts it on Jellyfin, the request is marked added by itself.")
            }
        } else if let rule = request.selectionRule {
            Section {
                Text(rule)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = rule
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy the rule", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .sensoryFeedback(.success, trigger: copied) { _, new in new }
                .task(id: copied) {
                    // Back to "Copy the rule", so a second copy shows too.
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            } header: {
                ListHeading("Set it up")
            } footer: {
                Text("Add a line to selection.txt: the rule, then ` | ` and the channel's epg.pw id. Then on the server: `systemctl --user start threadfin-m3u.service`.")
            }
        } else if request.status.isOpen {
            Section {
                NavigationLink {
                    ChannelSearchView(model: model, initialQuery: request.channel)
                } label: {
                    Label("Find it in the provider's list", systemImage: "magnifyingglass")
                }
            } footer: {
                Text("Typed by hand, so the provider's exact name isn't known yet.")
            }
        }
    }

    private func answer(_ request: ChannelRequest) -> some View {
        Group {
            Section {
                TextField("Optional", text: $reply, axis: .vertical)
                    .lineLimit(2...6)
                    .onChange(of: reply) { _, new in
                        if new.count > ChannelRequest.maxReply {
                            reply = String(new.prefix(ChannelRequest.maxReply))
                        }
                    }
            } header: {
                ListHeading("Reply")
            } footer: {
                Text("\(request.userName) sees it on the request page. \(reply.count)/\(ChannelRequest.maxReply)")
            }
            Section {
                if request.status == .pending {
                    Button {
                        Task { await model.decide(request, .approved, reply: reply, app) }
                    } label: {
                        Label("Approve", systemImage: "checkmark")
                    }
                }
                Button {
                    Task { await model.decide(request, .added, reply: reply, app) }
                } label: {
                    Label("Mark as added", systemImage: "tv.badge.wifi")
                }
                Button(role: .destructive) {
                    Task { await model.decide(request, .declined, reply: reply, app) }
                } label: {
                    Label("Decline", systemImage: "xmark")
                }
            } footer: {
                Text(request.status == .pending
                    ? "Approve says you're setting it up; mark it added once it's on Jellyfin."
                    : "Mark it added once it's on Jellyfin.")
            }
            .disabled(model.working.contains(request.id))
        }
    }
}

/// The provider's channels by name, to find the exact name of a channel typed
/// by hand. Tapping one copies its `selection.txt` rule.
struct ChannelSearchView: View {
    let model: ChannelRequestsModel
    let initialQuery: String

    @Environment(AppModel.self) private var app
    @State private var copiedId: String?
    @State private var copies = 0

    init(model: ChannelRequestsModel, initialQuery: String) {
        self.model = model
        self.initialQuery = initialQuery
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
            if !model.results.isEmpty {
                Text("Tap a channel to copy its selection.txt rule.")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
            ForEach(model.results) { entry in
                Button {
                    UIPasteboard.general.string = entry.selectionRule
                    copiedId = entry.id
                    copies += 1
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name)
                                .font(.subheadline.weight(.semibold))
                            if let group = entry.group.nonEmpty {
                                Text(group)
                                    .font(.footnote)
                                    .foregroundStyle(Look.quiet)
                            }
                        }
                        Spacer()
                        if copiedId == entry.id {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Look.good)
                        } else if entry.onJellyfin {
                            Text("On Jellyfin")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Look.good)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("Look up a channel")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Channel name")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .sensoryFeedback(.success, trigger: copies)
        .onAppear {
            if !initialQuery.isEmpty { model.query = initialQuery }
        }
        .task(id: model.query) {
            // A short pause, so typing doesn't search on every letter.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await model.search(app)
        }
    }
}
