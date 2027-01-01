import SwiftUI
import TreasurrKit

/// "What would you like to watch?": one big field, results as big rows.
struct SearchView: View {
    let canRequest: Bool
    let onAsked: (FamilyRequest) -> Void

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var search = FamilySearchModel()
    @State private var selected: FamilyTitle?
    @FocusState private var focused: Bool

    init(canRequest: Bool, onAsked: @escaping (FamilyRequest) -> Void) {
        self.canRequest = canRequest
        self.onAsked = onAsked
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                field
                    .padding(.horizontal, 20)
                ScrollView {
                    LazyVStack(spacing: 12) {
                        content
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .readableWidth(720)
            .padding(.top, 8)
            .background(NavyBackground())
            .navigationTitle("Find something")
            .navigationBarTitleDisplayMode(.inline)
            .familyCloseButton(dismiss)
            .familyBar()
        }
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
        .task(id: search.query) {
            // Wait for a pause in typing.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            await search.search(app)
        }
        .onAppear { focused = true }
        .sheet(item: $selected) { title in
            TitleSheet(title: title, canRequest: canRequest) { request in
                search.asked(request)
                onAsked(request)
            }
        }
    }

    private var field: some View {
        HStack(spacing: 12) {
            // The spinner takes the magnifying glass's place, so the clear
            // button stays put while it searches.
            Group {
                if search.searching {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "magnifyingglass")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: 26)
            TextField("A movie or show", text: $search.query, prompt: Text.familyPrompt("A movie or show"))
                .font(.title3)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit {
                    Task { await search.search(app) }
                }
            if !search.query.isEmpty {
                Button {
                    search.query = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(minHeight: 58)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private var content: some View {
        if let error = search.error {
            NoticeBanner(text: error.familyMessage, symbol: error.familySymbol)
        }
        if search.trimmedQuery.isEmpty {
            hint("Type the name of a movie or show.", symbol: "sparkles.tv")
        } else if search.results.isEmpty, !search.searching, search.resultsFor == search.trimmedQuery {
            hint("Nothing found for “\(search.resultsFor)”. Check the spelling, or try fewer words.", symbol: "questionmark.circle")
        }
        ForEach(search.results) { item in
            Button {
                selected = item
            } label: {
                SearchRow(item: item)
            }
            .buttonStyle(.plain)
        }
    }

    private func hint(_ text: String, symbol: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 40))
                .foregroundStyle(Theme.sky)
            Text(text)
                .font(.title3)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

/// A search result: poster, title, year and kind, and where it's at.
private struct SearchRow: View {
    let item: FamilyTitle

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // As on Home: words under the poster at the largest text sizes.
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        layout {
            FamilyPoster(path: item.smallPosterURL, kind: item.kind, width: 70)
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(large ? 4 : 2)
                    .multilineTextAlignment(.leading)
                Text([item.year, item.kind.label].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.65))
                if item.status.stage != .none {
                    StatusPill(status: item.status)
                }
            }
            if !large {
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.top, 4)
            }
        }
        .familyCard(padding: 12)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
