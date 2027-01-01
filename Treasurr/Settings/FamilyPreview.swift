import SwiftUI
import TreasurrKit

/// Settings → "Show Paul's TV": Treasurr turns into the family app, signed in
/// as Paul's own Jellyfin account, with real data. A "Treasurr" button (or the
/// toggle) goes back. Requests made here are real, in that account's name.
struct FamilyPreview: View {
    let onClose: () -> Void

    @State private var family = FamilyAppModel(role: .preview)

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    var body: some View {
        Group {
            if family.account != nil {
                FamilyRoot()
                    .environment(family)
            } else {
                PreviewSetup(family: family, onClose: onClose)
            }
        }
        // A slim bar above the preview, so it never covers the preview's own
        // back buttons.
        .safeAreaInset(edge: .top, spacing: 0) {
            if family.account != nil {
                HStack {
                    Button(action: onClose) {
                        Label("Treasurr", systemImage: "chevron.backward")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Back to Treasurr")
                    Spacer()
                    Text("Previewing Paul's TV")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .background(Theme.deep)
            }
        }
    }
}

/// The first time: which Jellyfin account is Paul's.
private struct PreviewSetup: View {
    let family: FamilyAppModel
    let onClose: () -> Void

    @Environment(AppModel.self) private var app
    @State private var people = FamilyPeopleModel()

    init(family: FamilyAppModel, onClose: @escaping () -> Void) {
        self.family = family
        self.onClose = onClose
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("See Treasurr the way family see Paul's TV. Pick your own Jellyfin account: the preview signs in as that account, so anything you ask for in it is a real request in its name.")
                        .foregroundStyle(.secondary)
                }
                if people.unavailable {
                    Section {
                        Text("The gateway doesn't have the family app yet. Deploy treasurr-api with D22 on the server.")
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = people.error {
                    Section {
                        ErrorRow(error: error)
                    }
                }
                Section("Which account is yours?") {
                    if people.people.isEmpty, !people.loaded {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                    ForEach(people.invitable) { person in
                        Button {
                            Task {
                                if let account = await people.previewAccount(as: person, app) {
                                    family.signedIn(account)
                                }
                            }
                        } label: {
                            HStack {
                                Text(person.name)
                                Spacer()
                                if people.previewing == person.id {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(people.previewing != nil)
                    }
                }
            }
            .navigationTitle("Paul's TV preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onClose) {
                        Label("Treasurr", systemImage: "chevron.backward")
                    }
                }
            }
            .task { await people.refresh(app) }
            .outcomeToast(people.outcome)
        }
    }
}
