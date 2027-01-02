import SwiftUI
import TreasurrKit

/// Find: everything there is. What's here says Watch, the rest Request. Three
/// choices on top; genres and "Ready now" sit behind one button.
struct FamilyFindScreen: View {
    let pages: FamilyPages
    let library: FamilyLibraryModel
    let search: FamilySearchModel

    @Environment(FamilyAppModel.self) private var app
    @State private var path: [FamilyRoute] = []
    @State private var filter = FamilyLibraryFilter()

    @ScaledMetric(relativeTo: .callout) private var poster: CGFloat = 102

    init(pages: FamilyPages, library: FamilyLibraryModel, search: FamilySearchModel) {
        self.pages = pages
        self.library = library
        self.search = search
    }

    private var searching: Bool { !search.trimmedQuery.isEmpty }
    private var narrowed: Bool { filter.readyOnly || filter.genre != nil }

    var body: some View {
        @Bindable var search = search
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Show", selection: $filter.kind) {
                        Text("All").tag(MediaKind?.none)
                        Text("Movies").tag(MediaKind?.some(.movie))
                        Text("Shows").tag(MediaKind?.some(.tv))
                    }
                    .pickerStyle(.segmented)
                    if narrowed {
                        Button {
                            filter.readyOnly = false
                            filter.genre = nil
                        } label: {
                            HStack(spacing: 8) {
                                Text([filter.genre?.label, filter.readyOnly ? "Ready now" : nil].compactMap { $0 }.joined(separator: ", "))
                                Image(systemName: "xmark").imageScale(.small)
                            }
                        }
                        .buttonStyle(.mainSmall)
                        .accessibilityHint("Shows everything again")
                    }
                    if searching { found } else { everything }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .readableWidth(900)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Paper())
            .navigationTitle("Find")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { narrowing }
            }
            .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "A movie or a show")
            .autocorrectionDisabled()
            .refreshable { await library.refresh(app, startOver: true) }
            .familyPages(pages, path: $path)
        }
        .task(id: search.query) {
            // Wait for a pause in typing.
            if searching { try? await Task.sleep(for: .milliseconds(450)) }
            guard !Task.isCancelled else { return }
            await search.search(app)
        }
        .onChange(of: filter) { _, new in
            Task { await library.show(new, app) }
        }
    }

    private var narrowing: some View {
        Menu {
            Toggle("Ready now", systemImage: "play.fill", isOn: $filter.readyOnly)
            // Search doesn't know genres.
            if !searching {
                Picker("Genre", selection: $filter.genre) {
                    Text("Every genre").tag(FamilyGenre?.none)
                    ForEach(FamilyGenre.allCases) { Text($0.label).tag(FamilyGenre?.some($0)) }
                }
            }
        } label: {
            Label("Narrow it down", systemImage: "line.3.horizontal.decrease")
        }
    }

    @ViewBuilder private var everything: some View {
        if let error = library.error {
            LookNotice(error.familyMessage, symbol: error.familySymbol)
            if library.titles.isEmpty {
                Button("Try again") { Task { await library.refresh(app) } }
                    .buttonStyle(.quiet)
            }
        } else if library.titles.isEmpty, library.loaded, library.next == nil {
            LookEmpty("Nothing like that", filter.readyOnly
                ? "It isn't here yet. Turn off Ready now to see what you can request."
                : "Try another genre.")
        }
        grid(library.titles) {
            if library.next != nil || (library.titles.isEmpty && library.error == nil && !library.loaded) {
                more
            }
        }
    }

    /// The end of the list: the next page comes when this shows.
    @ViewBuilder private var more: some View {
        if library.error != nil, !library.loading {
            Button("Show more") { Task { await library.more(app) } }
                .buttonStyle(.quiet)
                .padding(.top, 12)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 80)
                .task(id: library.next) {
                    // Again if a refresh came in between and took its place.
                    let wanted = library.next
                    while library.next == wanted, library.error == nil {
                        if !library.loading { await library.more(app) }
                        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                    }
                }
        }
    }

    @ViewBuilder private var found: some View {
        let results = search.results(filter)
        if let error = search.error {
            LookNotice(error.familyMessage, symbol: error.familySymbol)
        } else if results.isEmpty {
            if search.searching || search.resultsFor != search.trimmedQuery {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LookEmpty("Nothing found", search.results.isEmpty
                    ? "Nothing for “\(search.resultsFor)”. Check the spelling, or try fewer words."
                    : "Nothing with these choices. Tap All to see the rest.")
            }
        }
        grid(results) { EmptyView() }
    }

    private func grid(_ titles: [FamilyTitle], @ViewBuilder end: () -> some View) -> some View {
        // The end is a section's footer, so it's only made once it's near.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: min(poster, 160)), spacing: 14, alignment: .top)], alignment: .leading, spacing: 18) {
            Section {
                ForEach(titles) { title in
                    Button {
                        path.append(.title(title))
                    } label: {
                        FamilyPosterTile(title: title, status: pages.home.status(of: title))
                    }
                    .buttonStyle(.press)
                }
            } footer: {
                end()
            }
        }
    }
}
