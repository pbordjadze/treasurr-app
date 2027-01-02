import SwiftUI
import TreasurrKit

/// On the Live TV tab: who has Live TV when, and the way to reserve it.
struct ReservationsSection: View {
    let model: ReservationsModel
    let channels: [LiveChannel]
    let onReserve: () -> Void

    @Environment(FamilyAppModel.self) private var app

    var body: some View {
        LookSection("Save your spot") {
            if !model.reservations.isEmpty {
                RowsCard(model.reservations) { row($0) }
            }
            Text("Only one channel can play at a time. Reserve it for a game or a show, and nobody else can be on another channel then.")
                .font(.callout)
                .foregroundStyle(Look.quiet)
                .fixedSize(horizontal: false, vertical: true)
            Button("Reserve Live TV", action: onReserve)
                .buttonStyle(.quiet)
                .disabled(channels.isEmpty)
        }
    }

    private func row(_ reservation: LiveReservation) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(reservation.title ?? channelName(reservation))
                    .font(.look(.headline))
                Text("\(reservation.when) on \(channelName(reservation))")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                Text(reservation.mine ? "Yours" : "Reserved by someone else")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(reservation.mine ? Look.accent : Look.quiet)
            }
            Spacer(minLength: 0)
            if reservation.mine {
                Button("Take it back") {
                    Task { await model.cancel(reservation, app) }
                }
                .buttonStyle(.quietSmall)
                .fixedSize()
            }
        }
        .accessibilityElement(children: .contain)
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
                LookSection("Which channel?") {
                    RowsCard(channels) { channel in
                        NavigationLink(value: channel) {
                            HStack(spacing: 14) {
                                LogoTile(channel.logo, width: 54)
                                Text(channel.name)
                                    .font(.headline)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(.press)
                    }
                }
                .padding(20)
                .readableWidth(680)
            }
            .background(Paper())
            .navigationTitle("Reserve Live TV")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
            .navigationDestination(for: LiveChannel.self) { channel in
                ReserveProgrammeView(model: model, channel: channel) { dismiss() }
            }
        }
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
            LazyVStack(alignment: .leading, spacing: 0) {
                if let error = model.error {
                    LookNotice(error.familyMessage, symbol: error.familySymbol)
                }
                if model.loadingGuide {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else if model.days.isEmpty, model.error == nil {
                    Text("There's no programme list for this channel.")
                        .foregroundStyle(Look.quiet)
                }
                ForEach(model.days) { day in
                    Text(day.id.formatted(.dateTime.weekday(.wide).month().day()))
                        .font(.look(.title3))
                        .padding(.top, 18)
                        .padding(.bottom, 8)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(day.programmes, id: \.self) { programme in
                        row(programme)
                        Divider()
                    }
                }
            }
            .padding(20)
            .readableWidth(680)
        }
        .background(Paper())
        .navigationTitle(channel.name)
        .navigationBarTitleDisplayMode(.inline)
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
                    .foregroundStyle(Look.quiet)
                    .frame(minWidth: timeWidth, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(programme.title)
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                    if let refusal {
                        Text(refusal)
                            .font(.callout)
                            .foregroundStyle(Look.warn)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
        }
        .buttonStyle(.press)
        .disabled(refusal != nil || model.working)
        .opacity(refusal == nil ? 1 : 0.55)
    }
}
