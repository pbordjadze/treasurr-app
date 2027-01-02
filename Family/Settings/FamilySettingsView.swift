import SwiftUI
import TreasurrKit

/// Settings: who's signed in, how it works, and Sign out. (Live TV is a tab
/// for people who have it in Jellyfin; nothing to turn on here.)
struct FamilySettingsView: View {
    let home: FamilyHomeModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false
    @State private var signingOut = false

    init(home: FamilyHomeModel) {
        self.home = home
    }

    var body: some View {
        NavigationStack {
            Form {
                if let account = app.account {
                    Section {
                        HStack(spacing: 14) {
                            Image(systemName: "person.crop.circle.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(Theme.sky)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.person.name)
                                    .font(.title3.weight(.semibold))
                                Text("Signed in on \(account.device.name)")
                                    .font(.callout)
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Theme.card)
                }
                Section {
                    HowItWorksStep(number: 1, text: "Find a movie or show in the Library. If it says Watch, it's here. If not, tap Request.")
                    HowItWorksStep(number: 2, text: "It downloads by itself. Its page shows how far along it is.")
                    HowItWorksStep(number: 3, text: "When it says Ready to watch, open Jellyfin on your TV. It's there.")
                    HowItWorksStep(number: 4, text: "New seasons of shows you've watched come by themselves when they come out. No need to ask.")
                } header: {
                    Text("How it works")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                        .textCase(nil)
                }
                .listRowBackground(Theme.card)
                Section {
                    Button(role: .destructive) {
                        confirmSignOut = true
                    } label: {
                        HStack {
                            Text("Sign out")
                                .font(.title3)
                            Spacer()
                            if signingOut { ProgressView() }
                        }
                    }
                    .disabled(signingOut)
                } footer: {
                    Text("You can sign in again with an invite from Paul, or your TV account.")
                        .font(.callout)
                }
                .listRowBackground(Theme.card)
                Section {
                    LabeledContent("Version", value: Bundle.main.appVersion)
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(NavyBackground())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .familyCloseButton(dismiss)
            .confirmationDialog("Sign out of Paul's TV?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    Task {
                        signingOut = true
                        await app.signOut()
                        signingOut = false
                        dismiss()
                    }
                }
            } message: {
                Text("Your requests keep going. You'll need an invite or your TV account to get back in.")
            }
        }
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
    }
}

private struct HowItWorksStep: View {
    let number: Int
    let text: String

    /// The circle grows with the text, so the number never spills out.
    @ScaledMetric(relativeTo: .headline) private var badge: CGFloat = 30

    init(number: Int, text: String) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: badge, height: badge)
                .background(Theme.blue, in: Circle())
            Text(text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
