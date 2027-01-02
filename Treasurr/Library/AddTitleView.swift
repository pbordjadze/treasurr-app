import SwiftUI
import TreasurrKit

/// The plus: find a movie or show that isn't in the library and add it.
struct AddTitleView: View {
    let app: ArrApp
    let added: (LibraryRoute) -> Void

    @Environment(AppModel.self) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var model: AddTitleModel
    @State private var query: String
    @State private var searchOpen = true

    init(app: ArrApp, query: String = "", added: @escaping (LibraryRoute) -> Void) {
        self.app = app
        self.added = added
        _model = State(initialValue: AddTitleModel(app))
        _query = State(initialValue: query)
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            LookList {
                if let error = model.error {
                    Section {
                        ErrorRow(error: error)
                    }
                }
                Section {
                    if model.searching, model.results.isEmpty {
                        LoadingRow()
                    }
                    ForEach(model.sorted) { item in
                        if let id = item.inLibrary {
                            Button {
                                added(LibraryRoute(app, id: id, title: item.title))
                            } label: {
                                LookupRow(item: item, symbol: app == .radarr ? "film" : "tv")
                            }
                            .buttonStyle(.plain)
                        } else {
                            NavigationLink {
                                AddFormView(item: item, model: model, added: added)
                            } label: {
                                LookupRow(item: item, symbol: app == .radarr ? "film" : "tv")
                            }
                        }
                    }
                    if let searched = model.searched, model.results.isEmpty, !model.searching {
                        Text("Nothing found for “\(searched)”.")
                            .foregroundStyle(Look.quiet)
                    }
                }
            }
            .navigationTitle(app == .radarr ? "Add a movie" : "Add a show")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query, isPresented: $searchOpen, placement: .navigationBarDrawer(displayMode: .always),
                prompt: app == .radarr ? "Title, or tmdb:12345" : "Title, or tvdb:12345")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort", selection: $model.order) {
                            ForEach(AddTitleModel.Order.allCases) { Text($0.label).tag($0) }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("Sort")
                }
            }
            .task(id: query) {
                // A short pause, so typing doesn't search on every letter.
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                await model.search(query, context)
            }
            .task { await model.loadOptions(context) }
        }
    }
}

private struct LookupRow: View {
    let item: ArrLookup
    let symbol: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterImage(path: item.poster, symbol: symbol)
                .frame(width: 50, height: 75)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(item.facts)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                if item.inLibrary != nil {
                    Label("In your library", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Look.good)
                } else if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.caption)
                        .foregroundStyle(Look.quiet)
                        .lineLimit(2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// How to add it: remembered from the last time.
private struct AddFormView: View {
    let item: ArrLookup
    let model: AddTitleModel
    let added: (LibraryRoute) -> Void

    @Environment(AppModel.self) private var context

    init(item: ArrLookup, model: AddTitleModel, added: @escaping (LibraryRoute) -> Void) {
        self.item = item
        self.model = model
        self.added = added
    }

    var body: some View {
        @Bindable var model = model
        LookForm {
            Section {
                LookupRow(item: item, symbol: model.app == .radarr ? "film" : "tv")
                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.footnote)
                }
            }
            if model.options == nil, let error = model.optionsError {
                Section {
                    ErrorRow(error: error)
                    Button("Try again") { Task { await model.loadOptions(context) } }
                }
            }
            if let options = model.options {
                Section {
                    Picker("Monitor", selection: $model.choices.monitor) {
                        ForEach(ArrMonitor.choices(model.app)) { Text($0.label).tag($0) }
                    }
                    Picker("Quality profile", selection: $model.choices.profileId) {
                        ForEach(options.profiles) { Text($0.name).tag($0.id) }
                    }
                    if model.app == .radarr {
                        Picker("Download", selection: $model.choices.availability) {
                            ForEach(ArrAvailability.allCases) { Text($0.label).tag(Optional($0)) }
                        }
                    } else {
                        Picker("Type", selection: $model.choices.seriesType) {
                            ForEach(ArrSeriesType.allCases) { Text($0.label).tag(Optional($0)) }
                        }
                        Toggle("A folder per season", isOn: Binding(
                            get: { model.choices.seasonFolder ?? true }, set: { model.choices.seasonFolder = $0 }))
                    }
                    FolderPicker(folders: options.folders, selection: $model.choices.folderId)
                    TagRows(tags: options.tags, selection: Binding(
                        get: { Set(model.choices.tags) }, set: { model.choices.tags = $0.sorted() }))
                }
                Section {
                    Toggle("Start searching now", isOn: $model.choices.search)
                }
                Section {
                    Button {
                        Task {
                            guard let id = await model.add(item, context) else { return }
                            added(LibraryRoute(model.app, id: id, title: item.title))
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if model.adding {
                                ProgressView()
                            } else {
                                Text(model.app == .radarr ? "Add movie" : "Add show")
                                    .font(.headline)
                            }
                            Spacer()
                        }
                    }
                    .disabled(model.adding || options.profiles.isEmpty || options.folders.isEmpty)
                }
            } else if model.optionsError == nil {
                Section {
                    LoadingRow()
                }
            }
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .outcomeToast(model.outcome)
    }
}

struct FolderPicker: View {
    let folders: [ArrFolder]
    @Binding var selection: Int

    var body: some View {
        Picker("Folder", selection: $selection) {
            // The title's folder isn't one of these anymore: nothing is picked until Paul picks.
            if !folders.contains(where: { $0.id == selection }) {
                Text("Keep as it is").tag(selection)
            }
            ForEach(folders) { folder in
                Text(folder.freeSpace.map { "\(folder.name) · \(Format.bytes($0)) free" } ?? folder.name)
                    .tag(folder.id)
            }
        }
    }
}

/// Tags to tick; nothing when there are none.
struct TagRows: View {
    let tags: [ArrTag]
    @Binding var selection: Set<Int>

    var body: some View {
        if !tags.isEmpty {
            DisclosureGroup("Tags") {
                ForEach(tags) { tag in
                    Toggle(tag.label, isOn: Binding(
                        get: { selection.contains(tag.id) },
                        set: { on in
                            if on { selection.insert(tag.id) } else { selection.remove(tag.id) }
                        }))
                }
            }
        }
    }
}

struct EditTitleView: View {
    let saved: (WriteOutcome?) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: EditTitleModel

    init(model: EditTitleModel, saved: @escaping (WriteOutcome?) -> Void) {
        _model = State(initialValue: model)
        self.saved = saved
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            LookForm {
                if let error = model.error {
                    Section {
                        ErrorRow(error: error)
                    }
                }
                if let options = model.options {
                    Section {
                        Toggle("Monitored", isOn: $model.monitored)
                        if model.app == .sonarr {
                            Toggle("Monitor new seasons", isOn: $model.monitorNew)
                        }
                    }
                    Section {
                        Picker("Quality profile", selection: $model.profileId) {
                            ForEach(options.profiles) { Text($0.name).tag($0.id) }
                        }
                        if model.app == .radarr {
                            Picker("Download", selection: $model.availability) {
                                ForEach(ArrAvailability.allCases) { Text($0.label).tag($0) }
                            }
                        } else {
                            Picker("Type", selection: $model.seriesType) {
                                ForEach(ArrSeriesType.allCases) { Text($0.label).tag($0) }
                            }
                            Toggle("A folder per season", isOn: $model.seasonFolder)
                        }
                        TagRows(tags: options.tags, selection: $model.tags)
                    }
                    Section {
                        FolderPicker(folders: options.folders, selection: $model.folderId)
                    } footer: {
                        if model.movesFiles {
                            Text("The files move to the new folder. That can take a while for a lot of them.")
                        }
                    }
                } else if model.error == nil {
                    Section {
                        LoadingRow()
                    }
                }
            }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.saving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            Task {
                                guard await model.save(app) else { return }
                                saved(model.outcome)
                                dismiss()
                            }
                        }
                        .disabled(!model.hasChanges || model.options == nil)
                    }
                }
            }
            .task { await model.load(app) }
            .outcomeToast(model.outcome)
            .interactiveDismissDisabled(model.saving)
        }
    }
}
