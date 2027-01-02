import SwiftUI
import TreasurrKit

/// On the Live TV tab: who has Live TV when, and the way to reserve it.
struct ReservationsSection: View {
    let model: ReservationsModel
    let channels: [LiveChannel]
    let onReserve: () -> Void

    @Environment(FamilyAppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.reservations.isEmpty {
                FamilySectionTitle(text: "Reserved", symbol: "calendar")
                ForEach(model.reservations) { reservation in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(reservation.title ?? channelName(reservation))
                            .font(.headline)
                        Text("\(reservation.when) on \(channelName(reservation))")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.75))
                        if reservation.mine {
                            Text("Yours")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(Theme.mint)
                            Button("Take it back", systemImage: "arrow.uturn.backward") {
                                Task { await model.cancel(reservation, app) }
                            }
                            .font(.callout.weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .tint(.white)
                            .padding(.top, 6)
                        } else {
                            Text("Reserved by someone else")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(Theme.gold)
                        }
                    }
                    .familyCard(padding: 14)
                }
            }
            Button(action: onReserve) {
                Label("Reserve Live TV", systemImage: "calendar.badge.plus")
            }
            .buttonStyle(.bigQuiet)
            .disabled(channels.isEmpty)
            Text("Only one channel can play at a time. Reserve it for a game or a show, so nobody else is on another channel then. Start watching within 15 minutes, or it opens up for everyone.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private func channelName(_ reservation: LiveReservation) -> String {
        channels.first { $0.id == reservation.channelId }?.name ?? "another channel"
    }
}

/// Pick a channel, then the programme to reserve Live TV for.
struct ReserveView: View {
    let model: ReservationsModel
    let channels: [LiveChannel]

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var path: [LiveChannel] = []

    init(model: ReservationsModel, channels: [LiveChannel]) {
        self.model = model
        self.channels = channels
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    Text("Which channel?")
                        .font(.title2.bold())
                        .padding(.bottom, 6)
                    ForEach(channels) { channel in
                        NavigationLink(value: channel) {
                            HStack(spacing: 14) {
                                PosterImage(path: channel.logo, symbol: "tv", fit: true)
                                    .frame(width: 60, height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .accessibilityHidden(true)
                                Text(channel.name)
                                    .font(.headline)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward")
                                    .foregroundStyle(.white.opacity(0.5))
                                    .accessibilityHidden(true)
                            }
                            .familyCard(padding: 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
                .readableWidth(680)
            }
            .background(NavyBackground())
            .navigationTitle("Reserve Live TV")
            .navigationBarTitleDisplayMode(.inline)
            .familyCloseButton(dismiss)
            .familyBar()
            .navigationDestination(for: LiveChannel.self) { channel in
                ReserveProgrammeView(model: model, channel: channel) { dismiss() }
            }
        }
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
        .tint(Theme.sky)
        .task { await model.refresh(app) }
    }
}

private struct ReserveProgrammeView: View {
    let model: ReservationsModel
    let channel: LiveChannel
    let onDone: () -> Void

    @Environment(FamilyAppModel.self) private var app
    @State private var picked: LiveProgramme?
    @State private var problem: String?
    /// Every time as wide as "10:30 PM", so the titles line up.
    @ScaledMetric(relativeTo: .callout) private var timeWidth: CGFloat = 72

    init(model: ReservationsModel, channel: LiveChannel, onDone: @escaping () -> Void) {
        self.model = model
        self.channel = channel
        self.onDone = onDone
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let error = model.error {
                    NoticeBanner(text: error.familyMessage, symbol: error.familySymbol)
                }
                if model.loadingGuide {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else if model.days.isEmpty, model.error == nil {
                    Text("There's no programme list for this channel.")
                        .foregroundStyle(.white.opacity(0.7))
                }
                ForEach(model.days) { day in
                    Text(day.id.formatted(.dateTime.weekday(.wide).month().day()))
                        .font(.title3.bold())
                        .padding(.top, 10)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(day.programmes, id: \.self) { programme in
                        row(programme)
                    }
                }
            }
            .padding(20)
            .readableWidth(680)
        }
        .background(NavyBackground())
        .navigationTitle(channel.name)
        .navigationBarTitleDisplayMode(.inline)
        .familyBar()
        .task { await model.guide(channel, app) }
        .alert("That didn't work", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
        .confirmationDialog(
            "Reserve Live TV for \(picked?.title ?? "this")?",
            isPresented: Binding { picked != nil } set: { if !$0 { picked = nil } },
            titleVisibility: .visible, presenting: picked
        ) { programme in
            Button("Reserve") {
                Task {
                    if await model.reserve(programme, app) {
                        onDone()
                    } else {
                        problem = model.outcome?.message
                    }
                }
            }
        } message: { _ in
            Text("Others can still watch this channel then, but no other one. Start watching within 15 minutes, or it opens up for everyone. If Paul's server is recording, the recording goes first.")
        }
    }

    private func row(_ programme: LiveProgramme) -> some View {
        let refusal = model.refusal(programme)
        return Button {
            picked = programme
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(programme.start.formatted(date: .omitted, time: .shortened))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(minWidth: timeWidth, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(programme.title)
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                    if let refusal {
                        Text(refusal)
                            .font(.callout)
                            .foregroundStyle(Theme.gold)
                    }
                }
                Spacer(minLength: 0)
            }
            .familyCard(padding: 14)
        }
        .buttonStyle(.plain)
        .disabled(refusal != nil || model.working)
        .opacity(refusal == nil ? 1 : 0.55)
    }
}
