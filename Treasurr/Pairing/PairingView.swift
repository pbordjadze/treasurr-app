import AVFoundation
import SwiftUI
import TreasurrKit
import VisionKit

/// First launch: pair with the gateway by scanning the QR code from
/// `treasurr-api pair`. The Camera app works too (the link opens Treasurr),
/// and the code can be typed in.
struct PairingView: View {
    @Environment(AppModel.self) private var app
    @State private var showScanner = false
    @State private var showManual = false
    @State private var scanned: PairingLink?
    @State private var message: String?

    var body: some View {
        // Scrolls only when it doesn't fit (large text, a small phone).
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .foregroundStyle(Look.cream)
        .background { NightSky(moon: 88, rise: 0.12).ignoresSafeArea() }
        .statusBarHidden()  // by day its dark clock is lost on the night sky
        .sheet(isPresented: $showScanner, onDismiss: confirmScanned) {
            ScannerSheet(hint: "Point at the QR code from `treasurr-api pair`") { payload in
                if let link = PairingLink(scanned: payload) {
                    scanned = link
                    message = nil
                } else {
                    message = "That QR code isn't a Treasurr pairing code."
                }
                showScanner = false
            }
        }
        .sheet(isPresented: $showManual, onDismiss: confirmScanned) {
            ManualPairingView { link in
                scanned = link
                showManual = false
            }
        }
    }

    private var content: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 120)
            VStack(spacing: 12) {
                Text("Treasurr")
                    .font(.look(.largeTitle))
                Capsule().fill(Look.gold).frame(width: 64, height: 3)
                    .accessibilityHidden(true)
                Text("Your media server, in your pocket.")
            }
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                Step(number: 1, text: "On the server, run `treasurr-api pair`.")
                Step(number: 2, text: "Scan the QR code it prints, here or with the Camera app.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let notice = message ?? app.notice {
                Label(notice, systemImage: "info.circle")
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(spacing: 12) {
                Button {
                    Task { await startScanning() }
                } label: {
                    Label("Scan pairing code", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(.cream)
                Button("Enter the code instead") { showManual = true }
                    .buttonStyle(.veil)
            }
        }
        .frame(maxWidth: 480)
        .padding(28)
        .frame(maxWidth: .infinity)
    }

    /// Hands a scanned or typed link to the confirmation sheet once this sheet is gone.
    private func confirmScanned() {
        guard let link = scanned else { return }
        scanned = nil
        app.pendingLink = link
    }

    private func startScanning() async {
        guard DataScannerViewController.isSupported else {
            message = "This phone can't scan inside the app. Use the Camera app, or enter the code."
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            message = "Camera access is off for Treasurr. Turn it on in Settings, or use the Camera app."
            return
        }
        guard DataScannerViewController.isAvailable else {
            message = "The camera isn't available right now. Use the Camera app, or enter the code."
            return
        }
        showScanner = true
    }
}

private struct Step: View {
    let number: Int
    let text: LocalizedStringKey

    @ScaledMetric(relativeTo: .subheadline) private var badge: CGFloat = 26

    init(number: Int, text: LocalizedStringKey) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Look.night)
                .frame(width: badge, height: badge)
                .background(Circle().fill(Look.cream))
            Text(text)
        }
    }
}

/// Typing the server and code, for when scanning isn't an option.
struct ManualPairingView: View {
    let onDone: (PairingLink) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var server = ""
    @State private var code = ""
    @FocusState private var field: Field?

    private enum Field: Hashable {
        case server, code
    }

    init(onDone: @escaping (PairingLink) -> Void) {
        self.onDone = onDone
    }

    /// Typed, finished (not still on the first field) and not usable.
    private var badServer: Bool {
        let typed = server.trimmingCharacters(in: .whitespaces)
        return !typed.isEmpty && field != .server && PairingLink.validBaseURL(typed) == nil
    }

    private var link: PairingLink? {
        guard let base = PairingLink.validBaseURL(server),
              let normalized = PairingLink.normalizeCode(code)
        else { return nil }
        return PairingLink(baseURL: base, code: normalized)
    }

    var body: some View {
        NavigationStack {
            LookForm {
                Section {
                    TextField("example.com/treasurr", text: $server)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($field, equals: .server)
                        .submitLabel(.next)
                        .onSubmit { field = .code }
                } header: {
                    ListHeading("Server")
                } footer: {
                    if badServer {
                        Text("That isn't a server address Treasurr can use. It needs HTTPS, like the `server:` line printed by `treasurr-api pair`.")
                            .foregroundStyle(Look.bad)
                    } else {
                        Text("The `server:` line printed by `treasurr-api pair`. HTTPS only.")
                    }
                }
                Section {
                    TextField("ABCDE-23456", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                        .focused($field, equals: .code)
                        .submitLabel(.go)
                        .onSubmit {
                            if let link { onDone(link) }
                        }
                } header: {
                    ListHeading("Code")
                } footer: {
                    Text("Single use, expires after 5 minutes.")
                }
            }
            .navigationTitle("Enter code")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { field = .server }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Next") {
                        if let link { onDone(link) }
                    }
                    .disabled(link == nil)
                }
            }
        }
    }
}

/// Confirms where we're pairing and names this phone, then claims the code.
struct ConfirmPairingView: View {
    let link: PairingLink

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var deviceName = ""
    @State private var working = false
    @State private var error: String?
    @State private var paired = false

    init(link: PairingLink) {
        self.link = link
    }

    var body: some View {
        NavigationStack {
            LookForm {
                Section {
                    LabeledContent("Server", value: link.host)
                    LabeledContent("Code") {
                        Text(link.displayCode).monospaced()
                    }
                } footer: {
                    if app.session != nil {
                        Text("This replaces the current pairing. You'll confirm with Face ID.")
                    } else {
                        Text("Only pair with your own server.")
                    }
                }
                ListSection("Name this phone") {
                    TextField("iPhone", text: $deviceName)
                        .textInputAutocapitalization(.words)
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Look.bad)
                    }
                }
            }
            .navigationTitle("Pair this phone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Pair") { Task { await pair() } }
                            .disabled(trimmedName.isEmpty)
                    }
                }
            }
            .interactiveDismissDisabled(working)
            .sensoryFeedback(.success, trigger: paired)
            .onAppear {
                if deviceName.isEmpty { deviceName = UIDevice.current.name }
            }
        }
    }

    private var trimmedName: String {
        deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func pair() async {
        working = true
        error = nil
        defer { working = false }
        do {
            try await app.pair(link, deviceName: trimmedName)
            paired = true
        } catch PairingError.cancelled {
            // Face ID cancelled; stay on this sheet.
        } catch let apiError as APIError {
            if apiError.isUnauthorized {
                error = "That code is wrong, used or expired. Make a new one on the server."
            } else {
                error = apiError.localizedDescription
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
