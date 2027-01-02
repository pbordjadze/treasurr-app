import SwiftUI
import TreasurrKit

// Notes: jot down anything worth changing, from any screen. A note is only
// stored on the server (`treasurr-api notes` lists them there); nothing else
// happens, so there's no Face ID prompt in the way.

extension View {
    /// Adds the lightbulb button that opens the note sheet.
    func noteButton(screen: String) -> some View {
        modifier(NoteButtonModifier(screen: screen))
    }
}

private struct NoteButtonModifier: ViewModifier {
    let screen: String
    @State private var showing = false

    init(screen: String) {
        self.screen = screen
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showing = true
                    } label: {
                        Image(systemName: "lightbulb")
                    }
                    .accessibilityLabel("Note an idea")
                }
            }
            .sheet(isPresented: $showing) {
                NoteSheet(screen: screen)
            }
    }
}

enum NoteScreen {
    static func name(_ screen: String?) -> String {
        switch screen ?? "" {
        case "home": return "Home"
        case "stats": return "Stats"
        case "requests": return "Requests"
        case "activity": return "Downloads"
        case "livetv": return "Live TV"
        case "replay": return "Live TV's remote"
        case "settings": return "Settings"
        case "": return "the app"
        default: return screen ?? "the app"
        }
    }
}

struct NoteSheet: View {
    let screen: String

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var saving = false
    @State private var error: String?
    @State private var saved = false
    @FocusState private var focused: Bool

    init(screen: String) {
        self.screen = screen
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var tooLong: Bool {
        trimmed.unicodeScalars.count > Note.maxLength
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                TextEditor(text: $text)
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Look.surface, in: RoundedRectangle(cornerRadius: Look.radius, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("What did you notice? It's kept for the next time we work on Treasurr. Nothing happens now.")
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 16)
                                .allowsHitTesting(false)
                        }
                    }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Look.bad)
                }
                HStack {
                    Text("From \(NoteScreen.name(screen))")
                    Spacer()
                    Text("\(trimmed.unicodeScalars.count)/\(Note.maxLength)")
                        .foregroundStyle(tooLong ? Look.bad : Look.quiet)
                        .monospacedDigit()
                }
                .font(.footnote)
                .foregroundStyle(Look.quiet)
            }
            .padding()
            .navigationTitle("Note an idea")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(trimmed.isEmpty || tooLong)
                    }
                }
            }
            // Don't lose a half-written note to a stray swipe; Cancel still works.
            .interactiveDismissDisabled(!trimmed.isEmpty)
            .sensoryFeedback(.success, trigger: saved)
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        guard let client = app.client else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            _ = try await client.addNote(text: trimmed, screen: screen, appVersion: Bundle.main.appVersion)
            saved = true
            try? await Task.sleep(for: .milliseconds(300))
            dismiss()
        } catch let apiError as APIError {
            error = apiError.localizedDescription
            app.note(apiError)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Settings → Your notes: what's waiting for the next session, and what was done.
struct NotesListView: View {
    @Environment(AppModel.self) private var app
    @State private var notes: [Note] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var showNew = false

    var body: some View {
        LookList {
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Look.bad)
                }
            }
            let open = notes.filter { $0.done == nil }
            let done = notes.filter { $0.done != nil }
            Section {
                if open.isEmpty, error != nil {
                    EmptyView()  // the error above says it
                } else if open.isEmpty, loaded {
                    Text("Nothing noted yet. Tap the lightbulb on any screen when something's worth changing.")
                        .foregroundStyle(Look.quiet)
                } else if open.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
                ForEach(open) { note in
                    NoteRow(note: note)
                }
                .onDelete { offsets in
                    Task { await delete(offsets.map { open[$0] }) }
                }
            } header: {
                ListHeading("Waiting")
            } footer: {
                Text("Kept on the server for the next time we work on Treasurr.")
            }
            if !done.isEmpty {
                ListSection("Done") {
                    ForEach(done) { note in
                        NoteRow(note: note)
                    }
                    .onDelete { offsets in
                        Task { await delete(offsets.map { done[$0] }) }
                    }
                }
            }
        }
        .navigationTitle("Your notes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showNew = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Note an idea")
            }
        }
        .sheet(isPresented: $showNew, onDismiss: { Task { await load() } }) {
            NoteSheet(screen: "settings")
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        guard let client = app.client else { return }
        do {
            notes = try await client.notes()
            error = nil
        } catch is CancellationError {
            return
        } catch let apiError as APIError {
            error = apiError.localizedDescription
            app.note(apiError)
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    private func delete(_ targets: [Note]) async {
        guard let client = app.client else { return }
        let ids = Set(targets.map(\.id))
        notes.removeAll { ids.contains($0.id) }
        for note in targets {
            do {
                try await client.deleteNote(id: note.id)
            } catch {
                self.error = "Couldn't delete a note: \(error.localizedDescription)"
            }
        }
        await load()
    }
}

private struct NoteRow: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(note.text)
            Text("\(note.time.formatted(date: .abbreviated, time: .shortened)) · \(NoteScreen.name(note.screen))")
                .font(.footnote)
                .foregroundStyle(Look.quiet)
            if let done = note.done {
                Label {
                    Text(note.outcome.map { "\(done.formatted(date: .abbreviated, time: .omitted)): \($0)" }
                        ?? "Done \(done.formatted(date: .abbreviated, time: .omitted))")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Look.good)
                }
                .font(.footnote)
            }
        }
        .padding(.vertical, 2)
    }
}
