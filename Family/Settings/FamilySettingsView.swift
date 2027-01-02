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
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if let account = app.account {
                        HStack(spacing: 14) {
                            Text(account.person.firstName.prefix(1).uppercased())
                                .font(.look(.title))
                                .foregroundStyle(Look.cream)
                                .frame(width: 60, height: 60)
                                .background(Look.plum, in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.person.name).font(.look(.title3))
                                Text("Signed in on \(account.device.name)")
                                    .font(.callout)
                                    .foregroundStyle(Look.quiet)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    LookSection("How it works") {
                        VStack(alignment: .leading, spacing: 16) {
                            HowItWorksStep(number: 1, text: "Find a movie or show. If it says Watch, it's here. If not, tap Request.")
                            HowItWorksStep(number: 2, text: "It downloads by itself. Its page shows how far along it is.")
                            HowItWorksStep(number: 3, text: "When it says Ready to watch, play it here, or open Jellyfin on your TV.")
                            HowItWorksStep(number: 4, text: "New seasons of shows you've watched come by themselves.")
                        }
                        .lookCard()
                    }
                    VStack(spacing: 12) {
                        Button {
                            confirmSignOut = true
                        } label: {
                            if signingOut { ProgressView() } else { Text("Sign out").foregroundStyle(Look.bad) }
                        }
                        .buttonStyle(.quiet)
                        .disabled(signingOut)
                        Text("Version \(Bundle.main.appVersion)")
                            .font(.footnote)
                            .foregroundStyle(Look.quiet)
                    }
                }
                .padding(20)
                .readableWidth(560)
            }
            .background(Paper())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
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
    }
}

private struct HowItWorksStep: View {
    let number: Int
    let text: String

    /// Grows with the text, so the sentences line up.
    @ScaledMetric(relativeTo: .headline) private var badge: CGFloat = 20

    init(number: Int, text: String) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(number)")
                .font(.look(.title3))
                .foregroundStyle(Look.accent)
                .frame(width: badge)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
