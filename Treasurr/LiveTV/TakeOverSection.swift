import SwiftUI
import TreasurrKit

/// Live TV has one connection. Paul can claim it: whoever is watching gets a
/// minute's warning. Also everyone's reservations, to remove one if need be.
struct TakeOverSection: View {
    let model: LiveHoldsModel
    let people: FamilyPeopleModel
    let canEdit: Bool

    @Environment(AppModel.self) private var app
    @State private var asking = false
    /// Which account is Paul's own: the one Live TV is kept for.
    @AppStorage("takeOverPerson") private var personId = ""

    init(model: LiveHoldsModel, people: FamilyPeopleModel, canEdit: Bool) {
        self.model = model
        self.people = people
        self.canEdit = canEdit
    }

    private var person: FamilyPersonInfo? {
        people.people.first { $0.id == personId }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let hold = model.takeOver {
                mine(hold)
            } else if canEdit {
                shared
            }
            if !model.reservations.isEmpty {
                RowsCard(model.reservations) { reservation($0) }
            }
        }
    }

    private func mine(_ hold: LiveHold) -> some View {
        NightCard {
            Text("Live TV is yours")
                .font(.look(.title))
                .padding(.trailing, 72)
            Text(hold.start > .now
                ? "From \(hold.start.formatted(date: .omitted, time: .shortened)). It's free again 15 minutes after you stop."
                : "For 5 hours at most. It's free again 15 minutes after you stop.")
                .font(.callout)
                .padding(.trailing, 72)
            if canEdit {
                Button("Give it back") { Task { await model.remove(hold, app) } }
                    .buttonStyle(.creamSmall)
                    .padding(.top, 8)
            }
        }
    }

    private var shared: some View {
        NightCard {
            Text("One at a time")
                .font(.look(.title))
                .padding(.trailing, 72)
            Text("Everyone shares one connection. You can take it over.")
                .font(.callout)
                .padding(.trailing, 72)
            // The account goes under the button when they don't fit beside.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { controls }
                VStack(alignment: .leading, spacing: 10) { controls }
            }
            .padding(.top, 8)
        }
        .confirmationDialog("Take over Live TV?", isPresented: $asking, titleVisibility: .visible) {
            Button("Take over") {
                guard let person else { return }
                Task { await model.takeOver(for: person, app) }
            }
        } message: {
            Text("Anyone watching is told, and stopped in a minute. Recordings go on.")
        }
    }

    @ViewBuilder private var controls: some View {
        if person != nil {
            Button("Take over") { asking = true }
                .buttonStyle(.creamSmall)
        }
        Menu {
            Picker("Your account", selection: $personId) {
                ForEach(people.people.filter(\.liveTV)) { person in
                    Text(person.name).tag(person.id)
                }
            }
        } label: {
            Text(person.map { "For \($0.name)" } ?? "Choose your account")
        }
        .buttonStyle(.veilSmall)
        .accessibilityLabel(person.map { "Your account: \($0.name)" } ?? "Choose your account")
    }

    private func reservation(_ hold: LiveHold) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(hold.title ?? (hold.isTurn ? "Asked for a turn" : "Reserved"))
                    .font(.look(.headline))
                Text("\(name(hold)) · \(hold.start.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
            Spacer(minLength: 0)
            if canEdit {
                Button("Remove") { Task { await model.remove(hold, app) } }
                    .buttonStyle(.quietSmall)
                    .accessibilityLabel("Remove \(name(hold))'s reservation")
            }
        }
    }

    private func name(_ hold: LiveHold) -> String {
        people.people.first { $0.id == hold.userId }?.name ?? "Someone"
    }
}
