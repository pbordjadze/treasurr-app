import SwiftUI
import TreasurrKit

/// Settings → Devices: everything paired with the gateway. Other devices can be
/// revoked here (Face ID first); this phone unpairs from Settings.
struct DevicesView: View {
    @Environment(AppModel.self) private var app
    @State private var model = DevicesModel()

    var body: some View {
        LookList {
            if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            }
            Section {
                if model.devices.isEmpty, !model.loaded {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
                ForEach(model.devices) { device in
                    DeviceRow(device: device)
                        .swipeActions(edge: .trailing) {
                            if !device.isCurrent {
                                // Not role: .destructive, which slides the row
                                // away before Face ID says yes.
                                Button {
                                    Task { await model.revoke(device, app) }
                                } label: {
                                    Label("Revoke", systemImage: "xmark.circle")
                                }
                                .tint(Look.bad)
                            }
                        }
                }
            } footer: {
                Text("Swipe a device to revoke it; it stops working on its next request. This phone unpairs with Unpair in Settings.")
            }
        }
        .animation(.default, value: model.devices.map(\.id))
        .navigationTitle("Devices")
        .refreshable { await model.load(app) }
        .task { await model.load(app) }
        .outcomeToast(model.outcome)
    }
}

private struct DeviceRow: View {
    let device: DeviceRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(device.name)
                    .font(.body.weight(.semibold))
                if device.isCurrent {
                    Text("This phone")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Look.accent.opacity(0.15), in: Capsule())
                        .foregroundStyle(Look.accent)
                }
            }
            Text(device.scopes.joined(separator: ", "))
                .font(.footnote)
                .foregroundStyle(Look.quiet)
            Text(seenLine)
                .font(.footnote)
                .foregroundStyle(Look.quiet)
        }
        .padding(.vertical, 2)
    }

    private var seenLine: String {
        let paired = "Paired " + device.createdAt.formatted(date: .abbreviated, time: .omitted)
        guard let seen = device.seen else { return paired + ", never used" }
        return paired + ", last seen " + seen.formatted(.relative(presentation: .named))
    }
}

/// Settings → Recent changes: every write through the gateway, newest first,
/// from its audit log. Bodies aren't logged, so it says what kind of change,
/// not exactly what.
struct AuditView: View {
    @Environment(AppModel.self) private var app
    @State private var model = AuditModel()

    var body: some View {
        LookList {
            if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            }
            Section {
                if model.entries.isEmpty, model.error == nil {
                    if model.loaded {
                        Text("Nothing has been changed through Treasurr yet.")
                            .foregroundStyle(Look.quiet)
                    } else {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }
                ForEach(model.entries) { entry in
                    AuditRow(entry: entry)
                }
            } footer: {
                Text("The last 100 writes the gateway passed on, from any device.")
            }
        }
        .navigationTitle("Recent changes")
        .refreshable { await model.load(app) }
        .task { await model.load(app) }
    }
}

private struct AuditRow: View {
    let entry: AuditEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(entry.succeeded ? Look.good : Look.warn)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.summary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
        }
    }

    private var detail: String {
        var parts = [entry.deviceName ?? entry.device, entry.time.formatted(date: .abbreviated, time: .shortened)]
        if !entry.succeeded { parts.append(entry.result) }
        return parts.joined(separator: " · ")
    }
}
