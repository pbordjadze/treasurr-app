import SwiftUI
import TreasurrKit

/// "Leaving soon": what goes unless somebody keeps it.
struct LeavingSection: View {
    let share: FamilyShareModel
    let onOpen: (FamilyTitle) -> Void

    init(share: FamilyShareModel, onOpen: @escaping (FamilyTitle) -> Void) {
        self.share = share
        self.onOpen = onOpen
    }

    var body: some View {
        LookSection("Leaving soon") {
            if let problem = share.problem {
                LookNotice(problem.text, symbol: "info.circle")
            }
            RowsCard(share.leaving) { item in
                LeavingRow(item: item, share: share) { onOpen(item.title) }
            }
        }
    }
}

private struct LeavingRow: View {
    let item: FamilyLeaving
    let share: FamilyShareModel
    let onOpen: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    init(item: FamilyLeaving, share: FamilyShareModel, onOpen: @escaping () -> Void) {
        self.item = item
        self.share = share
        self.onOpen = onOpen
    }

    var body: some View {
        // At the largest text sizes the button goes under the words.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    LookPoster(item.title.smallPosterURL, symbol: item.title.kind.symbol, width: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title.title)
                            .font(.look(.headline))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        LeavingWords(item: item, share: share)
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.press)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows more about it")
            KeepButton(item: item, share: share)
        }
    }
}

/// When it goes, or that it stays.
struct LeavingWords: View {
    let item: FamilyLeaving
    let share: FamilyShareModel

    init(item: FamilyLeaving, share: FamilyShareModel) {
        self.item = item
        self.share = share
    }

    var body: some View {
        let kept = share.kept.contains(item.id)
        Text(kept ? "Kept. Thank you!" : item.sentence())
            .font(.subheadline)
            .multilineTextAlignment(.leading)
            .foregroundStyle(kept ? Look.good : Look.quiet)
    }
}

/// "Keep it", until it's kept.
struct KeepButton: View {
    let item: FamilyLeaving
    let share: FamilyShareModel

    @Environment(FamilyAppModel.self) private var app

    init(item: FamilyLeaving, share: FamilyShareModel) {
        self.item = item
        self.share = share
    }

    var body: some View {
        if !share.kept.contains(item.id), item.title.itemId != nil {
            Button {
                Task { await share.keep(item, app) }
            } label: {
                if share.keeping.contains(item.id) {
                    ProgressView()
                } else {
                    Text("Keep it")
                }
            }
            .buttonStyle(.quietSmall)
            .fixedSize()
            .disabled(share.keeping.contains(item.id))
            .accessibilityLabel("Keep \(item.title.title)")
        }
    }
}

/// "Sent to you": what other people thought they'd like.
struct SentSection: View {
    let share: FamilyShareModel
    let onOpen: (FamilyTitle) -> Void

    @Environment(FamilyAppModel.self) private var app

    init(share: FamilyShareModel, onOpen: @escaping (FamilyTitle) -> Void) {
        self.share = share
        self.onOpen = onOpen
    }

    var body: some View {
        LookSection("Sent to you") {
            RowsCard(share.sent) { row($0) }
        }
    }

    private func row(_ item: FamilySent) -> some View {
        HStack(spacing: 4) {
            Button {
                onOpen(item.title)
            } label: {
                HStack(spacing: 12) {
                    LookPoster(item.title.smallPosterURL, symbol: item.title.kind.symbol, width: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title.title)
                            .font(.look(.headline))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("From \(item.from)")
                            .font(.subheadline)
                            .foregroundStyle(Look.quiet)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.press)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows more about it")
            Button {
                Task { await share.forget(item, app) }
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Look.quiet)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.press)
            .padding(.trailing, -10)
            .accessibilityLabel("Remove \(item.title.title)")
        }
    }
}

/// "Send to someone": everybody else with the app, a tap each.
struct SendSheet: View {
    let friends: [FamilyFriend]

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: FamilySendModel

    init(title: FamilyTitle, friends: [FamilyFriend]) {
        self.friends = friends
        _model = State(initialValue: FamilySendModel(title))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("It shows up on their Home, with your name.")
                        .foregroundStyle(Look.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                    if let problem = model.problem {
                        LookNotice(problem, symbol: "info.circle")
                    }
                    RowsCard(friends) { row($0) }
                }
                .padding(20)
                .readableWidth(560)
            }
            .background(Paper())
            .navigationTitle("Send \(model.title.title)")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
        }
        .presentationDetents([.medium, .large])
        .sensoryFeedback(.success, trigger: model.done.count)
    }

    private func row(_ friend: FamilyFriend) -> some View {
        let done = model.done.contains(friend.id)
        return Button {
            Task { await model.send(to: friend, app) }
        } label: {
            HStack(spacing: 14) {
                Text(friend.name).font(.look(.headline))
                Spacer(minLength: 0)
                if model.sending == friend.id {
                    ProgressView()
                } else if done {
                    Label("Sent", systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Look.good)
                } else {
                    Text("Send")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Look.accent)
                }
            }
            .frame(minHeight: 36)
        }
        .buttonStyle(.press)
        .disabled(done || model.sending != nil)
        .accessibilityLabel(done ? "Sent to \(friend.name)" : "Send to \(friend.name)")
    }
}

/// After "Not for me": what that did, and a way back.
struct NotForMeNote: View {
    let suggest: FamilySuggestModel

    @Environment(FamilyAppModel.self) private var app

    init(suggest: FamilySuggestModel) {
        self.suggest = suggest
    }

    var body: some View {
        ZStack {
            if let title = suggest.undo {
                HStack(spacing: 12) {
                    Text("We won't suggest \(title.title) again.")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Undo") { Task { await suggest.takeBack(app) } }
                        .font(.headline)
                        .frame(minHeight: 44)
                }
                .foregroundStyle(Look.cream)
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
                .background(Look.night, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .readableWidth(560)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: title.id) {
                    do { try await Task.sleep(for: .seconds(7)) } catch { return }
                    suggest.forgetUndo(title)
                }
            }
        }
        .animation(.spring(duration: 0.35), value: suggest.undo?.id)
    }
}
