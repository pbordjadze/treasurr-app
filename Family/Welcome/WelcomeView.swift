import AVFoundation
import SwiftUI
import TreasurrKit
import VisionKit

/// The first screen: what Paul's TV is, and the ways in. An invite link opens
/// straight onto "Join as Mom?".
struct WelcomeView: View {
    @Environment(FamilyAppModel.self) private var app
    @State private var join = FamilyJoinModel()
    @State private var scanning = false
    @State private var signingIn = false
    /// Why the camera can't open, if it can't.
    @State private var cameraNote: String?

    init() {}

    var body: some View {
        // Centered on tall screens, scrolling on small ones.
        GeometryReader { geometry in
            ScrollView {
                content
                    .frame(minHeight: geometry.size.height)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .animation(.spring(duration: 0.4), value: join.invite)
        .task(id: app.pendingInvite) {
            guard let invite = app.pendingInvite else { return }
            await join.open(invite)
        }
        .sheet(isPresented: $scanning) {
            ScannerSheet(hint: "Point at the code Paul sent you") { text in
                scanning = false
                Task { await join.open(scanned: text) }
            }
        }
        .sheet(isPresented: $signingIn, onDismiss: { join.clearProblem() }) {
            SignInView(join: join)
        }
    }

    private var content: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 32)
            FamilyMark(size: 108)
            VStack(spacing: 10) {
                Text("Paul's TV")
                    .font(.largeTitle.bold())
                Text("Ask for movies and shows, and see when they're ready to watch.")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
            }
            if let notice = app.notice, join.invite == nil {
                NoticeBanner(text: notice, symbol: "info.circle")
            }
            if join.invite != nil {
                JoinCard(join: join)
                    .transition(.scale(scale: 0.95).combined(with: .opacity))
            } else {
                ways
            }
            Spacer(minLength: 24)
        }
        .padding(24)
        .readableWidth(560)
    }

    /// The camera, once it's allowed; otherwise a plain reason.
    private func startScanning() async {
        join.clearProblem()
        cameraNote = nil
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            cameraNote = "Paul's TV isn't allowed to use the camera. Turn it on in the Settings app under Paul's TV, or tap the link Paul sent instead."
            return
        }
        guard DataScannerViewController.isAvailable else {
            cameraNote = "The camera isn't available right now. Tap the link Paul sent instead."
            return
        }
        scanning = true
    }

    private var ways: some View {
        VStack(spacing: 14) {
            if DataScannerViewController.isSupported {
                Button {
                    Task { await startScanning() }
                } label: {
                    Label("Scan Paul's code", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(.big)
            }
            Button {
                join.clearProblem()
                cameraNote = nil
                signingIn = true
            } label: {
                Label("Sign in with your TV account", systemImage: "person.crop.circle")
            }
            .buttonStyle(BigButtonStyle(prominent: !DataScannerViewController.isSupported))
            if let problem = cameraNote ?? join.problem {
                NoticeBanner(text: problem, symbol: "exclamationmark.circle")
            }
            Text("Got a link from Paul in a message? Just tap it.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.top, 6)
        }
    }
}

/// "Join as Mom?": who the invite is for, and one button.
private struct JoinCard: View {
    let join: FamilyJoinModel
    @Environment(FamilyAppModel.self) private var app

    var body: some View {
        VStack(spacing: 18) {
            if join.checking {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                Text("Checking your invite…")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.8))
            } else if let preview = join.preview {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.sky)
                    .symbolEffect(.bounce, value: preview.person.name)
                Text("Join as \(preview.person.firstName)?")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                Text("This invite is for \(preview.person.name). It works once, on this \(ThisDevice.word).")
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                if let problem = join.problem {
                    NoticeBanner(text: problem, symbol: "exclamationmark.circle")
                }
                Button {
                    Task {
                        if let account = await join.join(deviceName: deviceName(for: preview.person)) {
                            app.signedIn(account)
                        }
                    }
                } label: {
                    if join.working {
                        ProgressView().tint(Theme.navy)
                    } else {
                        Text("Join")
                    }
                }
                .buttonStyle(.big)
                .disabled(join.working)
                Button("Not you? Ask Paul for your own invite.") {
                    join.cancelInvite()
                    app.pendingInvite = nil
                }
                .font(.callout)
                .foregroundStyle(Theme.sky)
            } else {
                Image(systemName: "envelope.badge.shield.half.filled")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.gold)
                Text(join.problem ?? "That invite didn't work.")
                    .font(.title3)
                    .multilineTextAlignment(.center)
                Button("Try another way") {
                    join.cancelInvite()
                    app.pendingInvite = nil
                }
                .buttonStyle(.bigQuiet)
            }
        }
        .familyCard(padding: 24)
    }

    /// iPads get "Mom's iPad"; the server calls phones "Mom's phone".
    private func deviceName(for person: FamilyPerson) -> String? {
        UIDevice.current.userInterfaceIdiom == .pad ? "\(person.firstName)'s iPad" : nil
    }
}

/// "Sign in with your TV account": the name and password they use on the TV.
struct SignInView: View {
    let join: FamilyJoinModel
    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var serverText = ""
    @FocusState private var field: Field?

    private enum Field: Hashable {
        case server, name, password
    }

    init(join: FamilyJoinModel) {
        self.join = join
    }

    private var server: URL? {
        app.server ?? PairingLink.validBaseURL(serverText)
    }

    var body: some View {
        @Bindable var join = join
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Use the name and password you use for Paul's TV on your TV.")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.8))
                    if app.server == nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Server address (from Paul)")
                                .font(.headline)
                            TextField("Server address", text: $serverText, prompt: Text.familyPrompt("example.com/treasurr"))
                                .textContentType(.URL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($field, equals: .server)
                                .submitLabel(.next)
                                .onSubmit { field = .name }
                                .familyField()
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Name")
                            .font(.headline)
                        TextField("Name", text: $join.username, prompt: Text.familyPrompt("Your name on the TV"))
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($field, equals: .name)
                            .submitLabel(.next)
                            .onSubmit { field = .password }
                            .familyField()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Password")
                            .font(.headline)
                        SecureField("Password", text: $join.password, prompt: Text.familyPrompt("Password"))
                            .textContentType(.password)
                            .focused($field, equals: .password)
                            .submitLabel(.go)
                            .onSubmit { signIn() }
                            .familyField()
                    }
                    if let problem = join.problem {
                        NoticeBanner(text: problem, symbol: "exclamationmark.circle")
                    }
                    Button(action: signIn) {
                        if join.working {
                            ProgressView().tint(Theme.navy)
                        } else {
                            Text("Sign in")
                        }
                    }
                    .buttonStyle(.big)
                    .disabled(!join.canSignIn || server == nil)
                    Text("Forgot it? Paul can send you an invite link instead.")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .padding(24)
                .readableWidth(560)
            }
            .background(NavyBackground())
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { field = app.server == nil ? .server : .name }
        }
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
    }

    private func signIn() {
        guard let server, join.canSignIn else { return }
        Task {
            // No device name: the server calls it "{name}'s phone".
            if let account = await join.signIn(server: server) {
                dismiss()
                app.signedIn(account)
            }
        }
    }
}
