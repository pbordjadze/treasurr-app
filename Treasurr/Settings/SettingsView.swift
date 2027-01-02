import SwiftUI
import TreasurrKit

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var health: Health?
    @State private var healthFailed = false
    @State private var me: Me?
    @State private var confirmUnpair = false
    @State private var working = false
    @AppStorage(RootView.previewKey) private var previewFamily = false
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue
    @AppStorage(LibrarySpotlight.key) private var spotlight = false

    var body: some View {
        NavigationStack {
            LookForm {
                if let session = app.session {
                    ListSection("This phone") {
                        LabeledContent("Name", value: session.device.name)
                        LabeledContent("Access", value: session.device.scopes.joined(separator: ", "))
                        LabeledContent("Paired", value: (me?.createdAt ?? session.pairedAt).formatted(date: .abbreviated, time: .shortened))
                        LabeledContent("Device ID") {
                            Text(session.device.id).monospaced()
                        }
                    }
                    ListSection("Gateway") {
                        LabeledContent("Server", value: session.baseURL.host() ?? session.baseURL.absoluteString)
                        LabeledContent("Version", value: health?.version ?? (healthFailed ? "Not reachable" : "…"))
                    }
                    if session.canRevokeItself {
                        Section {
                            NavigationLink {
                                DevicesView()
                            } label: {
                                Label("Devices", systemImage: "iphone.gen3")
                            }
                            NavigationLink {
                                AuditView()
                            } label: {
                                Label("Recent changes", systemImage: "clock.arrow.circlepath")
                            }
                        } footer: {
                            Text("Everything paired with the gateway, and every change made through it.")
                        }
                        Section {
                            Toggle(isOn: $previewFamily) {
                                Label("Show Paul's TV", systemImage: "tv")
                            }
                            NavigationLink {
                                FamilyPeopleView()
                            } label: {
                                Label("Family", systemImage: "person.2.fill")
                            }
                            NavigationLink {
                                HelperReportsView()
                            } label: {
                                Label("Live TV helper", systemImage: "wrench.and.screwdriver")
                            }
                        } footer: {
                            Text("Show Paul's TV turns Treasurr into the family app, signed in as you, until you go back. Invite family to it, and see what the Live TV helper found when they asked for help.")
                        }
                    }
                    Section {
                        Button(role: .destructive) {
                            confirmUnpair = true
                        } label: {
                            if working {
                                ProgressView()
                            } else {
                                Text("Unpair this phone")
                            }
                        }
                        .disabled(working)
                    } footer: {
                        Text("Revokes this phone's token on the gateway and removes it from the Keychain. You'll need a new code from the server to pair again.")
                    }
                }
                Section {
                    NavigationLink {
                        NotesListView()
                    } label: {
                        Label("Your notes", systemImage: "lightbulb")
                    }
                } footer: {
                    Text("Ideas noted with the lightbulb, waiting for the next time we work on Treasurr.")
                }
                Section {
                    Picker(selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.label).tag($0.rawValue) }
                    } label: {
                        Label("Appearance", systemImage: "circle.lefthalf.filled")
                    }
                    Toggle(isOn: $spotlight) {
                        Label("Find titles in Spotlight", systemImage: "magnifyingglass")
                    }
                } footer: {
                    Text("Spotlight shows your movies and shows when you search this phone, even while Treasurr is locked. Opening one still asks for Face ID.")
                }
                .onChange(of: spotlight) { _, on in
                    if on { LibrarySpotlight.updateFromCache() } else { LibrarySpotlight.clear() }
                }
                ListSection("About") {
                    LabeledContent("Treasurr", value: Bundle.main.appVersion)
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Unpair this phone?", isPresented: $confirmUnpair, titleVisibility: .visible) {
                Button("Unpair", role: .destructive) {
                    Task {
                        working = true
                        await app.unpair()
                        working = false
                    }
                }
            } message: {
                Text("Treasurr will stop working on this phone until you pair it again.")
            }
            .task {
                guard let client = app.client else { return }
                health = try? await client.health()
                healthFailed = health == nil
                me = try? await client.me()
            }
        }
    }
}
