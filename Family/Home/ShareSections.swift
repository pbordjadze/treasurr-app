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
        VStack(alignment: .leading, spacing: 12) {
            FamilySectionTitle(text: "Leaving soon", symbol: "clock")
            if let problem = share.problem {
                NoticeBanner(text: problem.text, symbol: "info.circle")
            }
            ForEach(share.leaving) { item in
                LeavingCard(item: item, share: share) { onOpen(item.title) }
            }
        }
        .padding(.horizontal, 20)
    }
}

private struct LeavingCard: View {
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
                HStack(spacing: 14) {
                    FamilyPoster(path: item.title.smallPosterURL, kind: item.title.kind, width: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title.title)
                            .font(.headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        LeavingWords(item: item, share: share)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows more about it")
            KeepButton(item: item, share: share)
        }
        .familyCard(padding: 12)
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
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(kept ? Theme.mint : Theme.gold)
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
                Group {
                    if share.keeping.contains(item.id) {
                        ProgressView().tint(Theme.navy)
                    } else {
                        Text("Keep it")
                    }
                }
                .font(.headline)
                .foregroundStyle(Theme.navy)
                .padding(.horizontal, 16)
                .frame(minWidth: 92, minHeight: 46)
                .background(.white, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
            .buttonStyle(.plain)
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
    @ScaledMetric(relativeTo: .body) private var scaledWidth: CGFloat = 268
    private var width: CGFloat { min(scaledWidth, 330) }

    init(share: FamilyShareModel, onOpen: @escaping (FamilyTitle) -> Void) {
        self.share = share
        self.onOpen = onOpen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FamilySectionTitle(text: "Sent to you", symbol: "paperplane.fill")
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(share.sent) { item in
                        card(item)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
        }
    }

    private func card(_ item: FamilySent) -> some View {
        HStack(spacing: 4) {
            Button {
                onOpen(item.title)
            } label: {
                HStack(spacing: 14) {
                    FamilyPoster(path: item.title.smallPosterURL, kind: item.title.kind, width: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title.title)
                            .font(.headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("From \(item.from)")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows more about it")
            Button {
                Task { await share.forget(item, app) }
            } label: {
                Image(systemName: "xmark")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(item.title.title)")
        }
        .familyCard(padding: 12)
        .frame(width: width)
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
                VStack(alignment: .leading, spacing: 14) {
                    Text("It shows up in their Library, with your name.")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                    if let problem = model.problem {
                        NoticeBanner(text: problem, symbol: "info.circle")
                    }
                    ForEach(friends) { friend in
                        row(friend)
                    }
                }
                .padding(20)
                .readableWidth(560)
            }
            .background(NavyBackground())
            .navigationTitle("Send \(model.title.title)")
            .navigationBarTitleDisplayMode(.inline)
            .familyBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
        .sensoryFeedback(.success, trigger: model.done.count)
    }

    private func row(_ friend: FamilyFriend) -> some View {
        let done = model.done.contains(friend.id)
        return Button {
            Task { await model.send(to: friend, app) }
        } label: {
            HStack(spacing: 14) {
                Text(friend.name)
                    .font(.title3.weight(.semibold))
                Spacer(minLength: 0)
                if model.sending == friend.id {
                    ProgressView().tint(.white)
                } else if done {
                    Label("Sent", systemImage: "checkmark")
                        .font(.headline)
                        .foregroundStyle(Theme.mint)
                } else {
                    Image(systemName: "paperplane.fill")
                        .foregroundStyle(Theme.sky)
                }
            }
            .frame(minHeight: 32)
            .familyCard(padding: 16)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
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
                        .font(.callout.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Undo") { Task { await suggest.takeBack(app) } }
                        .font(.headline)
                        .foregroundStyle(Theme.sky)
                        .frame(minHeight: 44)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(Theme.blue, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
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
