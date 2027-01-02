import SwiftUI
import TreasurrKit

/// A movie in Radarr: its file, the monitor switch, searching by itself or by
/// hand, what happened to it, and editing or deleting it.
struct ArrMovieView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: ArrMovieModel
    @State private var editing = false
    @State private var deleting = false
    @State private var deletingFile: ArrFile?
    /// The name the link knew, until Radarr answers (no "Movie" flash).
    private let title: String?

    init(id: Int, title: String? = nil) {
        _model = State(initialValue: ArrMovieModel(id: id))
        self.title = title
    }

    var body: some View {
        TitleScreen(
            title: model.movie?.title ?? title ?? "Movie",
            facts: model.movie.map(facts)?.joined(separator: " · ") ?? "",
            poster: model.movie?.poster
        ) {
            if let movie = model.movie {
                MovieSections(movie: movie, model: model, deletingFile: $deletingFile)
            } else if let error = model.error {
                LookNotice(error.localizedDescription)
            } else {
                LoadingPage()
            }
        }
        .toolbar {
            if let movie = model.movie {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { editing = true } label: { Label("Edit", systemImage: "pencil") }
                        Button {
                            Task { await model.rescan(app) }
                        } label: {
                            Label("Refresh from TMDB", systemImage: "arrow.clockwise")
                        }
                        Section { TitleLinks(links: movie.links) }
                        if app.canDelete {
                            Section {
                                Button(role: .destructive) { deleting = true } label: { Label("Delete…", systemImage: "trash") }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .refreshable { await model.load(app) }
        .task { await model.load(app) }
        .sheet(isPresented: $editing) {
            if let movie = model.movie {
                EditTitleView(model: EditTitleModel(movie)) { outcome in
                    Task { await model.changed(outcome, app) }
                }
            }
        }
        .sheet(isPresented: $deleting) {
            if let movie = model.movie {
                DeleteTitleSheet(app: .radarr, title: movie.title, size: movie.sizeOnDisk ?? 0) { files, exclude in
                    await model.delete(files: files, exclude: exclude, app)
                } deleted: {
                    deleting = false
                    dismiss()
                }
                .outcomeToast(model.outcome)
            }
        }
        .confirmationDialog(
            "Delete this file?", isPresented: Binding(get: { deletingFile != nil }, set: { if !$0 { deletingFile = nil } }),
            titleVisibility: .visible, presenting: deletingFile
        ) { file in
            Button("Delete and stop monitoring", role: .destructive) {
                Task { await model.delete(file, unmonitor: true, app) }
            }
            Button("Delete, and let Radarr look for another", role: .destructive) {
                Task { await model.delete(file, unmonitor: false, app) }
            }
        } message: { file in
            Text("\(Format.bytes(file.size ?? 0)) goes from the server. This can't be undone.")
        }
        .outcomeToast(model.outcome)
    }
}

private func facts(_ movie: ArrMovie) -> [String] {
    movie.facts + [movie.certification, movie.studio].compactMap { $0 }.filter { !$0.isEmpty }
}

private struct MovieSections: View {
    let movie: ArrMovie
    let model: ArrMovieModel
    @Binding var deletingFile: ArrFile?

    @Environment(AppModel.self) private var app

    var body: some View {
        TitleStateCard(state: movie.fileState, ratings: movie.ratings)
        VStack(spacing: 10) {
            if movie.hasFile == true {
                Button("Look for a better copy") { Task { await model.search(app) } }
                    .buttonStyle(.quiet)
                    .disabled(model.working)
            } else {
                Button("Search now") { Task { await model.search(app) } }
                    .buttonStyle(.main)
                    .disabled(model.working)
            }
            NavigationLink("Pick a release") {
                ReleasesView(.movie(movie.id), title: movie.title)
            }
            .buttonStyle(.quiet)
        }
        MonitorCard("Keep looking for it", isOn: movie.isMonitored) { on in
            Task { await model.setMonitored(on, app) }
        }
        .disabled(model.working)
        if let overview = movie.overview, !overview.isEmpty {
            LookSection("About") { Text(overview) }
        }
        if !model.files.isEmpty || !model.extras.isEmpty {
            LookSection("Files") {
                if !model.files.isEmpty {
                    RowsCard(model.files) { fileRow($0) }
                }
                ForEach(model.extras) { extra in
                    Label(extra.name, systemImage: extra.type == "subtitle" ? "captions.bubble" : "doc")
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                }
            }
        }
        LinkCard("History", symbol: "clock.arrow.circlepath") {
            TitleHistoryView(.radarr, id: movie.id)
        }
        details
    }

    private func fileRow(_ file: ArrFile) -> some View {
        HStack(spacing: 8) {
            NavigationLink {
                FileView(file: file)
            } label: {
                FileRow(file: file).frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.press)
            if app.canDelete {
                Menu {
                    Button(role: .destructive) { deletingFile = file } label: { Label("Delete…", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .accessibilityLabel("More for this file")
            }
        }
    }

    private var details: some View {
        DetailsCard {
            DetailRow("Quality profile", model.options?.profileName(movie.qualityProfileId))
            DetailRow("Downloads", movie.minimumAvailability.flatMap(ArrAvailability.init)?.label)
            DetailRow("In cinemas", day(movie.inCinemas))
            DetailRow("Digital release", day(movie.digitalRelease))
            DetailRow("On disc", day(movie.physicalRelease))
            DetailRow("Genres", movie.genres.joined(separator: ", "))
            DetailRow("Original language", movie.originalLanguage?.name)
            DetailRow("Tags", model.options?.tagNames(movie.tags).joined(separator: ", "))
            DetailRow("Folder", movie.rootFolderPath)
            DetailRow("Size", movie.sizeOnDisk.flatMap { $0 > 0 ? Format.bytes($0) : nil })
            DetailRow("Added", day(movie.added))
        }
    }

    private func day(_ text: String?) -> String? {
        text.flatMap { GatewayDay.parse(String($0.prefix(10))) }?.formatted(date: .abbreviated, time: .omitted)
    }
}
