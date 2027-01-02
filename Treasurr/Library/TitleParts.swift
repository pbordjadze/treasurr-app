import SwiftUI
import TreasurrKit

// Pieces the movie, show and episode pages share.

/// How much of it is here, and what the critics thought.
struct TitleStateCard: View {
    let state: MediaState?
    let ratings: ArrRatings?

    var body: some View {
        let labels = ratings?.labels ?? []
        if state != nil || !labels.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                if let state {
                    StateBadge(state: state, lineLimit: nil)
                }
                if !labels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 24) {
                            ForEach(labels, id: \.site) { rating in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(rating.value)
                                        .font(.look(.title3))
                                        .monospacedDigit()
                                    Text(rating.site)
                                        .font(.footnote)
                                        .foregroundStyle(Look.quiet)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
            }
            .lookCard()
        }
    }
}

/// Radarr's and Sonarr's monitor switch, in words.
struct MonitorCard: View {
    let title: String
    let isOn: Bool
    let onChange: (Bool) -> Void

    init(_ title: String, isOn: Bool, onChange: @escaping (Bool) -> Void) {
        self.title = title
        self.isOn = isOn
        self.onChange = onChange
    }

    var body: some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: { onChange($0) }))
            .tint(Look.plum)
            .lookCard(14)
    }
}

/// A row of a page's details; nothing when there's no value.
struct DetailRow: View {
    let label: String
    let value: String?

    init(_ label: String, _ value: String?) {
        self.label = label
        self.value = value
    }

    var body: some View {
        if let value, !value.isEmpty {
            LabeledContent(label) {
                Text(value)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}

struct LoadingRow: View {
    var body: some View {
        HStack {
            Spacer()
            ProgressView()
            Spacer()
        }
    }
}

/// A file: its name and what's in it.
struct FileRow: View {
    let file: ArrFile

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(file.name ?? "File")
                .font(.subheadline)
                .lineLimit(2)
            Text(file.summary)
                .font(.footnote)
                .foregroundStyle(Look.quiet)
        }
        .multilineTextAlignment(.leading)
    }
}

struct FileView: View {
    let file: ArrFile

    var body: some View {
        LookList {
            if let name = file.name {
                Section {
                    Text(name)
                        .textSelection(.enabled)
                }
            }
            Section {
                ForEach(file.details, id: \.label) { DetailRow($0.label, $0.value) }
            }
        }
        .navigationTitle("File")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Removing a movie or a show: what goes, said before Face ID asks.
struct DeleteTitleSheet: View {
    let app: ArrApp
    let title: String
    let size: Double
    /// True when it's gone.
    let delete: (_ files: Bool, _ exclude: Bool) async -> Bool
    let deleted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var files = false
    @State private var exclude = false
    @State private var working = false

    init(
        app: ArrApp, title: String, size: Double,
        delete: @escaping (_ files: Bool, _ exclude: Bool) async -> Bool, deleted: @escaping () -> Void
    ) {
        self.app = app
        self.title = title
        self.size = size
        self.delete = delete
        self.deleted = deleted
    }

    private var noun: String { app == .radarr ? "movie" : "show" }

    var body: some View {
        NavigationStack {
            LookForm {
                Section {
                    if size > 0 {
                        Toggle("Delete its files too", isOn: $files)
                    }
                    Toggle("Don't add it again from lists", isOn: $exclude)
                } footer: {
                    if size == 0 {
                        Text("\(app.name) forgets this \(noun). It has no files.")
                    } else if files {
                        Text("Deletes \(Format.bytes(size)) from the server. Nobody can watch it anymore, and this can't be undone.")
                    } else {
                        Text("\(app.name) forgets this \(noun), but its files stay and people can still watch it.")
                    }
                }
                Section {
                    Button(role: .destructive) {
                        Task {
                            working = true
                            let done = await delete(files, exclude)
                            working = false
                            if done { deleted() }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if working {
                                ProgressView()
                            } else {
                                Text(files ? "Delete the \(noun) and its files" : "Remove from \(app.name)")
                            }
                            Spacer()
                        }
                    }
                    .disabled(working)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(working)
                }
            }
        }
        .presentationDetents([.medium])
        .interactiveDismissDisabled(working)
    }
}
