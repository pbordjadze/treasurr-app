import SwiftUI
import TreasurrKit

/// Welcome or the Library, in Paul's colors. Treasurr shows it too, as a preview.
struct FamilyRoot: View {
    @Environment(FamilyAppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        ZStack {
            NavyBackground()
            if let account = app.account {
                FamilyTabs()
                    .id(account.device.id)
                    .transition(.opacity)
            } else {
                WelcomeView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: app.account?.device.id)
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
        .tint(Theme.sky)
        .alert("You're already signed in", isPresented: $app.alreadySignedIn) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This \(ThisDevice.word) is signed in as \(app.account?.person.firstName ?? "someone") already. To use an invite for someone else, sign out in Settings first.")
        }
    }
}
