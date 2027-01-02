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
        List {
            if let movie = model.movie {
                MovieSections(movie: movie, model: model, deletingFile: $deletingFile)
            } else if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            } else {
                Section {
                    LoadingRow()
                }
            }
        }
        .navigationTitle(model.movie?.title ?? title ?? "Movie")
        .navigationBarTitleDisplayMode(.inline)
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

private struct MovieSections: View {
    let movie: ArrMovie
    let model: ArrMovieModel
    @Binding var deletingFile: ArrFile?

    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            LibraryHeader(
                poster: movie.poster, symbol: "film", title: movie.title,
                facts: movie.facts + [movie.certification, movie.studio].compactMap { $0 }.filter { !$0.isEmpty },
                state: movie.fileState, ratings: movie.ratings)
        }
        Section {
            Toggle(isOn: Binding(
                get: { movie.isMonitored },
                set: { on in Task { await model.setMonitored(on, app) } }
            )) {
                Label("Monitored", systemImage: "eye")
            }
            .disabled(model.working)
            Button {
                Task { await model.search(app) }
            } label: {
                Label("Search for it now", systemImage: "magnifyingglass")
            }
            .disabled(model.working)
            NavigationLink {
                ReleasesView(.movie(movie.id), title: movie.title)
            } label: {
                Label("Pick a release", systemImage: "list.bullet.rectangle")
            }
        } footer: {
            Text("Radarr downloads monitored movies when a release turns up. Searching asks the indexers right away.")
        }
        if let overview = movie.overview, !overview.isEmpty {
            Section("About") {
                Text(overview)
            }
        }
        if !model.files.isEmpty || !model.extras.isEmpty {
            Section("Files") {
                ForEach(model.files) { file in
                    NavigationLink {
                        FileView(file: file)
                    } label: {
                        FileRow(file: file)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if app.canDelete {
                            // Not role: .destructive, which slides the row away before the question.
                            Button { deletingFile = file } label: { Label("Delete", systemImage: "trash") }
                                .tint(.red)
                        }
                    }
                }
                ForEach(model.extras) { extra in
                    Label(extra.name, systemImage: extra.type == "subtitle" ? "captions.bubble" : "doc")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        Section("Details") {
            NavigationLink {
                TitleHistoryView(.radarr, id: movie.id)
            } label: {
                Label("History", systemImage: "clock.arrow.circlepath")
            }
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
