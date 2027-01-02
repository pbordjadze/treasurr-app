import SwiftUI
import TreasurrKit

/// "phone" or "iPad", for sentences about this device.
enum ThisDevice {
    @MainActor static var word: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "phone"
    }
}

/// Paul's colors: dark blue. The app is always dark, so white
/// text sits on navy everywhere and contrast stays high.
enum Theme {
    static let navy = Color(red: 0.024, green: 0.059, blue: 0.169)
    static let deep = Color(red: 0.012, green: 0.031, blue: 0.102)
    static let blue = Color(red: 0.141, green: 0.314, blue: 0.706)
    static let bright = Color(red: 0.247, green: 0.459, blue: 0.937)
    static let sky = Color(red: 0.710, green: 0.800, blue: 1.0)
    static let gold = Color(red: 1.0, green: 0.788, blue: 0.341)
    static let mint = Color(red: 0.392, green: 0.890, blue: 0.639)
    /// Words about a download: lighter than `bright`, to read on navy.
    static let loading = Color(red: 0.561, green: 0.698, blue: 1.0)

    /// Behind the tabs.
    static let bar = Color(red: 0.016, green: 0.039, blue: 0.118)

    /// Cards and fields on the navy background.
    static let card = Color.white.opacity(0.08)
    static let cardStroke = Color.white.opacity(0.12)
    static let field = Color.white.opacity(0.12)

    static var gradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 0.039, green: 0.102, blue: 0.271), navy, deep],
            startPoint: .top, endPoint: .bottom)
    }
}

/// Live TV has its own look: dark slate and steel blue, with tighter corners.
enum LiveTheme {
    static let background = Color(red: 0.125, green: 0.125, blue: 0.125)
    static let bar = Color(red: 0.094, green: 0.094, blue: 0.125)
    static let card = Color(red: 0.188, green: 0.188, blue: 0.251)
    static let notice = Color(red: 0.125, green: 0.125, blue: 0.251)
    static let steel = Color(red: 0.122, green: 0.337, blue: 0.549)
    static let accent = Color(red: 0.561, green: 0.733, blue: 0.878)
    static let live = Color(red: 0.776, green: 0.184, blue: 0.184)
}

extension EnvironmentValues {
    /// Backgrounds, cards and bars as on Live TV. Sheets opened there follow.
    @Entry var liveLook = false
}

/// The full-screen background behind every screen.
struct NavyBackground: View {
    @Environment(\.liveLook) private var live

    init() {}

    var body: some View {
        if live {
            LiveTheme.background.ignoresSafeArea()
        } else {
            Theme.gradient.ignoresSafeArea()
        }
    }
}

private struct FamilyCard: ViewModifier {
    let padding: CGFloat
    @Environment(\.liveLook) private var live

    init(padding: CGFloat) {
        self.padding = padding
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: live ? 12 : 22, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(live ? LiveTheme.card : Theme.card, in: shape)
            .overlay(shape.strokeBorder(live ? .clear : Theme.cardStroke))
    }
}

private struct FamilyBar: ViewModifier {
    @Environment(\.liveLook) private var live

    init() {}

    func body(content: Content) -> some View {
        content.toolbarBackground(live ? LiveTheme.background : Theme.navy, for: .navigationBar)
    }
}

extension View {
    /// A rounded card on the navy background.
    func familyCard(padding: CGFloat = 18) -> some View {
        modifier(FamilyCard(padding: padding))
    }

    /// A big text field: large type, roomy, easy to hit.
    func familyField() -> some View {
        self
            .font(.title3)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Keeps content readable on an iPad: centered, not wider than this.
    func readableWidth(_ width: CGFloat = 640) -> some View {
        frame(maxWidth: width).frame(maxWidth: .infinity)
    }

    /// The navigation bar: clear at the top, navy once something scrolls
    /// under it, so text never runs under the clock or the bar's buttons.
    func familyBar() -> some View {
        modifier(FamilyBar())
    }

    /// The way out of a sheet, in the same corner on every one.
    func familyCloseButton(_ dismiss: DismissAction) -> some View {
        toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                FamilyCloseButton { dismiss() }
            }
        }
    }
}

/// The system's round X on iOS 26; "Close" before it.
struct FamilyCloseButton: View {
    let action: () -> Void

    var body: some View {
        if #available(iOS 26.0, *) {
            Button(role: .close, action: action)
        } else {
            Button("Close", action: action)
                .font(.headline)
        }
    }
}

extension Text {
    /// A text field's hint, light enough to read on navy (the default gray
    /// isn't).
    static func familyPrompt(_ text: String) -> Text {
        Text(text).foregroundStyle(.white.opacity(0.5))
    }
}

/// The one big button a screen is about: full width, white on navy.
struct BigButtonStyle: ButtonStyle {
    var prominent = true

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 58)
            .padding(.horizontal, 20)
            .foregroundStyle(prominent ? Theme.navy : Color.white)
            .background(prominent ? Color.white : Color.white.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

extension ButtonStyle where Self == BigButtonStyle {
    static var big: BigButtonStyle { BigButtonStyle() }
    static var bigQuiet: BigButtonStyle { BigButtonStyle(prominent: false) }
}

/// The app's mark: a TV on Paul's blue.
struct FamilyMark: View {
    var size: CGFloat = 96

    var body: some View {
        Image(systemName: "tv.fill")
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [Theme.bright, Theme.blue, Theme.navy], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(.white.opacity(0.15)))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
            .accessibilityHidden(true)
    }
}

/// How a status looks: a color and a symbol to go with the words.
extension FamilyStatus {
    var color: Color {
        switch stage {
        case .ready, .partial: Theme.mint
        case .downloading: Theme.bright
        case .approved, .unknown: Theme.sky
        case .waiting: Theme.gold
        case .failed: .orange
        case .declined, .none, .unavailable: .white.opacity(0.6)
        }
    }

    /// The color of its words on their own (no pill behind them): under a
    /// poster, white is the one that invites.
    var wordColor: Color {
        switch stage {
        case .none: .white
        case .downloading: Theme.loading
        case .approved, .unknown: Theme.gold
        default: color
        }
    }

    var symbol: String {
        switch stage {
        case .ready: "checkmark.circle.fill"
        case .partial: "circle.lefthalf.filled"
        case .downloading: "arrow.down.circle.fill"
        case .approved, .unknown: "paperplane.fill"
        case .waiting: "hourglass"
        case .failed: "exclamationmark.triangle.fill"
        case .declined: "hand.raised.fill"
        case .none: "plus.circle"
        case .unavailable: "nosign"
        }
    }
}

/// "Waiting for Paul", "Downloading · 45%": a colored pill, with a bar while
/// downloading.
struct StatusPill: View {
    let status: FamilyStatus
    var large = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(status.stage == .ready ? "Ready to watch!" : status.label, systemImage: status.symbol)
                .font((large ? Font.headline : Font.subheadline).weight(.semibold))
                .foregroundStyle(status.color)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(status.color.opacity(0.16), in: Capsule())
            if status.stage == .downloading, let progress = status.progress {
                ProgressLine(value: progress, tint: Theme.bright)
                    .frame(maxWidth: 200)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A gentle note at the top of a screen: "Can't reach Paul's TV right now."
struct NoticeBanner: View {
    let text: String
    var symbol = "wifi.exclamationmark"

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(.white.opacity(0.85))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A poster, rounded, with a gentle placeholder.
struct FamilyPoster: View {
    let path: String?
    let kind: MediaKind
    var width: CGFloat = 120

    var body: some View {
        PosterImage(path: path, symbol: kind == .tv ? "tv" : "film")
            .frame(width: width, height: width * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: width * 0.1, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: width * 0.1, style: .continuous).strokeBorder(.white.opacity(0.08)))
            .accessibilityHidden(true)
    }
}
