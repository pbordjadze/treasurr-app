import CoreImage.CIFilterBuiltins
import SwiftUI
import TreasurrKit

/// Settings → Family: Jellyfin accounts, who has Paul's TV, and invites (a
/// QR code and a link, Face ID first). Gateway D22.
struct FamilyPeopleView: View {
    @Environment(AppModel.self) private var app
    @State private var model = FamilyPeopleModel()

    init() {}

    var body: some View {
        @Bindable var model = model
        LookList {
            if model.unavailable {
                Section {
                    Text("The gateway doesn't have the family app yet. Deploy treasurr-api with D22 on the server.")
                        .foregroundStyle(Look.quiet)
                }
            }
            if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            }
            if !model.needSeerr.isEmpty {
                Section {
                    ForEach(model.needSeerr) { person in
                        Label("\(person.name) can't ask for things yet", systemImage: "person.badge.clock")
                    }
                } footer: {
                    Text("They have the app but no Seerr account. In Seerr: Users → Import Jellyfin Users.")
                }
            }
            Section {
                if model.people.isEmpty, !model.loaded {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
                ForEach(model.invitable) { person in
                    PersonRow(person: person, inviting: model.inviting == person.id) {
                        Task { await model.invite(person, app) }
                    }
                }
            } header: {
                ListHeading("Paul's TV")
            } footer: {
                Text("An invite is a QR code and a link for one person. It works once, for a week. Whoever opens it first joins as that person, so send it only to them.")
            }
            if !model.homeOnly.isEmpty {
                Section {
                    ForEach(model.homeOnly) { person in
                        Text(person.name)
                            .foregroundStyle(Look.quiet)
                    }
                } header: {
                    ListHeading("Home only")
                } footer: {
                    Text("Jellyfin lets these accounts in only from the home network. Turn on remote access for one in Jellyfin to invite them.")
                }
            }
        }
        .navigationTitle("Family")
        .refreshable { await model.refresh(app) }
        .task { await model.refresh(app) }
        .outcomeToast(model.outcome)
        .sheet(item: $model.invite) { link in
            InviteSheet(link: link)
        }
    }
}

private struct PersonRow: View {
    let person: FamilyPersonInfo
    let inviting: Bool
    let onInvite: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(person.name)
                    .font(.body.weight(.semibold))
                // In a row while they fit, else stacked: never two-line pills.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { tags }
                    VStack(alignment: .leading, spacing: 4) { tags }
                }
            }
            Spacer()
            Button(action: onInvite) {
                if inviting {
                    ProgressView()
                } else {
                    Text("Invite")
                }
            }
            .buttonStyle(.quietSmall)
            .disabled(inviting)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var tags: some View {
        if person.devices > 0 {
            Tag(text: person.devices == 1 ? "Has the app" : "On \(person.devices) devices", color: Look.good)
        }
        if !person.seerr {
            Tag(text: "No Seerr account", color: Look.warn)
        }
        if person.liveTV {
            Tag(text: "Live TV", color: Look.accent)
        }
    }
}

private struct Tag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

/// The invite: a QR code to show or print, and the link to send.
private struct InviteSheet: View {
    let link: FamilyInviteLink

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    init(link: FamilyInviteLink) {
        self.link = link
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Text("Invite for \(link.person.name)")
                        .font(.look(.title2))
                    if let image = QRCode.image(link.url) {
                        Image(uiImage: image)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 280)
                            .padding(16)
                            .background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .accessibilityLabel("QR code for the invite")
                    }
                    Text("They scan it with the Camera, install Paul's TV from TestFlight, and tap Open. Works once, until \(link.expires.formatted(date: .abbreviated, time: .shortened)).")
                        .font(.callout)
                        .foregroundStyle(Look.quiet)
                        .multilineTextAlignment(.center)
                    if let url = URL(string: link.url) {
                        ShareLink(item: url, message: Text("Your invite to Paul's TV. Tap the link on your phone or iPad:")) {
                            Label("Send the link", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.main)
                    }
                    Button {
                        UIPasteboard.general.string = link.url
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy the link", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.quiet)
                    .sensoryFeedback(.success, trigger: copied) { _, new in new }
                    .task(id: copied) {
                        guard copied else { return }
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                }
                .padding(24)
            }
            .background(Paper())
            .navigationTitle("Invite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

enum QRCode {
    /// A crisp QR code for text, or nil.
    static func image(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cgImage = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// Settings → Live TV helper: every check, newest first (gateway D23).
struct HelperReportsView: View {
    @Environment(AppModel.self) private var app
    @State private var model = HelperReportsModel()

    init() {}

    var body: some View {
        LookList {
            if model.unavailable {
                Section {
                    Text("The gateway doesn't have the Live TV helper yet.")
                        .foregroundStyle(Look.quiet)
                }
            }
            if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            }
            if !model.unavailable {
                Section {
                    if model.reports.isEmpty, model.error == nil {
                        if model.loaded {
                            Text("No checks yet. They show up here when someone taps “Live TV acting up?” in Paul's TV.")
                                .foregroundStyle(Look.quiet)
                        } else {
                            HStack {
                                Spacer()
                                ProgressView()
                                Spacer()
                            }
                        }
                    }
                    ForEach(model.reports) { report in
                        NavigationLink {
                            HelperReportView(report: report)
                        } label: {
                            HelperReportRow(report: report)
                        }
                    }
                } footer: {
                    if model.reports.isEmpty, model.loaded, model.error == nil {
                        Text("Off until the gateway's config has [helper] enabled = true and an Anthropic API key. Check `treasurr-api helper --dry-run` first.")
                    }
                }
            }
        }
        .navigationTitle("Live TV helper")
        .refreshable { await model.refresh(app) }
        .task { await model.refresh(app) }
    }
}

private struct HelperReportRow: View {
    let report: HelperReport

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(report.person.name)
                    .font(.body.weight(.semibold))
                Spacer()
                Text(report.created.formatted(.relative(presentation: .named)))
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
            Text(report.problemLabel)
                .font(.subheadline)
            HStack(spacing: 6) {
                switch report.status {
                case "checking":
                    Label("Checking", systemImage: "hourglass")
                        .foregroundStyle(Look.warn)
                case "failed":
                    Label("Didn't finish", systemImage: "xmark.circle")
                        .foregroundStyle(Look.bad)
                default:
                    Label(report.fixed ? "Fixed" : "Looked into", systemImage: report.fixed ? "wand.and.stars" : "checkmark.circle")
                        .foregroundStyle(report.fixed ? Look.good : Look.quiet)
                }
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.vertical, 2)
    }
}

private struct HelperReportView: View {
    let report: HelperReport

    var body: some View {
        LookList {
            Section {
                LabeledContent("Who", value: report.person.name)
                LabeledContent("Problem", value: report.problemLabel)
                LabeledContent("Asked", value: report.created.formatted(date: .abbreviated, time: .shortened))
            }
            // Sentences get their own rows, not a narrow right-hand column.
            if let note = report.note, !note.isEmpty {
                ListSection("Their note") {
                    Text(note)
                }
            }
            if let summary = report.summary {
                ListSection("What's going on") {
                    Text(summary)
                }
            }
            if let cause = report.likelyCause, !cause.isEmpty {
                ListSection("Likely cause") {
                    Text(cause)
                }
            }
            if !report.actions.isEmpty {
                ListSection("What it did") {
                    ForEach(report.actions, id: \.self) { action in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(action.label, systemImage: action.ok ? "checkmark.circle.fill" : "xmark.circle")
                                .foregroundStyle(action.ok ? Look.good : Look.quiet)
                            Text(action.detail)
                                .font(.footnote)
                                .foregroundStyle(Look.quiet)
                        }
                    }
                }
            }
            if !report.findings.isEmpty {
                ListSection("Findings") {
                    ForEach(report.findings, id: \.self) { Text($0).font(.callout) }
                }
            }
            if !report.suggestions.isEmpty {
                ListSection("Suggestions for you") {
                    ForEach(report.suggestions, id: \.self) { Text($0).font(.callout) }
                }
            }
            if let message = report.message {
                ListSection("What they saw") {
                    Text(message)
                }
            }
            if let error = report.error {
                ListSection("Error") {
                    Text(error)
                        .font(.callout.monospaced())
                        .foregroundStyle(Look.quiet)
                }
            }
        }
        .navigationTitle(report.problemLabel)
        .navigationBarTitleDisplayMode(.inline)
    }
}
