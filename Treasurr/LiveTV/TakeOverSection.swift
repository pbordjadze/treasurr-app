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
        Section {
            if let hold = model.takeOver {
                LabeledContent("Live TV is yours") {
                    Text(hold.start > .now ? "from \(hold.start.formatted(date: .omitted, time: .shortened))" : "now")
                }
                if canEdit {
                    Button("Give it back") {
                        Task { await model.remove(hold, app) }
                    }
                }
            } else if canEdit {
                Picker("Your account", selection: $personId) {
                    Text("Choose").tag("")
                    ForEach(people.people.filter(\.liveTV)) { person in
                        Text(person.name).tag(person.id)
                    }
                }
                Button("Take over Live TV") { asking = true }
                    .disabled(person == nil)
                    .confirmationDialog("Take over Live TV?", isPresented: $asking, titleVisibility: .visible) {
                        Button("Take over") {
                            guard let person else { return }
                            Task { await model.takeOver(for: person, app) }
                        }
                    } message: {
                        Text("Anyone watching is told, and stopped in a minute. Recordings go on.")
                    }
            }
            ForEach(model.reservations) { hold in
                VStack(alignment: .leading, spacing: 2) {
                    Text(hold.title ?? (hold.isTurn ? "Asked for a turn" : "Reserved"))
                    Text("\(name(hold)) · \(hold.start.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .swipeActions(edge: .trailing) {
                    if canEdit {
                        Button {
                            Task { await model.remove(hold, app) }
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                        .tint(.red)
                    }
                }
            }
        } header: {
            Text("The connection")
        } footer: {
            Text("After a takeover Live TV stays yours while you watch, for 5 hours at most, and is free again 15 minutes after you stop.")
        }
    }

    private func name(_ hold: LiveHold) -> String {
        people.people.first { $0.id == hold.userId }?.name ?? "Someone"
    }
}
