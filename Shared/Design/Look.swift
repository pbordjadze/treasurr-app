import SwiftUI
import UIKit

/// The look both apps share: paper and serif titles, one purple for the button
/// a screen is about, and gold only for the moon and its stars.
enum Look {
    /// Behind every screen.
    static let paper = adaptive((0.949, 0.945, 0.957), (0.078, 0.067, 0.090))
    /// Cards, sheets and rows.
    static let surface = adaptive((1, 1, 1), (0.130, 0.110, 0.150))
    /// Under the words of the main button, the same day and night.
    static let plum = Color(red: 0.482, green: 0.247, blue: 0.494)
    /// Purple for words, symbols and lines: lighter at night, to be read.
    static let accent = adaptive((0.482, 0.247, 0.494), (0.835, 0.663, 0.855))
    /// The second of two series in a chart.
    static let soft = adaptive((0.765, 0.655, 0.780), (0.475, 0.380, 0.520))
    /// Only the moon, the stars and their sparkles.
    static let gold = Color(red: 0.788, green: 0.635, blue: 0.290)
    /// Words on the night sky.
    static let cream = Color(red: 0.965, green: 0.925, blue: 0.851)
    static let night = Color(red: 0.227, green: 0.110, blue: 0.290)
    /// Quieter words that still read well.
    static let quiet = Color.primary.opacity(0.66)
    /// Under fields, quiet buttons and the empty part of a ring.
    static let fill = Color.primary.opacity(0.08)
    static let hairline = Color.primary.opacity(0.09)
    static let good = adaptive((0.165, 0.475, 0.310), (0.478, 0.808, 0.608))
    static let warn = adaptive((0.680, 0.330, 0.070), (0.961, 0.682, 0.400))
    static let bad = adaptive((0.769, 0.169, 0.110), (1, 0.400, 0.350))

    static let radius: CGFloat = 20

    private static func adaptive(_ day: (Double, Double, Double), _ night: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }

    /// Navigation titles in the serif. Once, when the app starts.
    @MainActor static func styleNavigationTitles() {
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: serif(.largeTitle, size: 34, weight: .bold)]
        bar.titleTextAttributes = [.font: serif(.headline, size: 17, weight: .semibold)]
    }

    private static func serif(_ style: UIFont.TextStyle, size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let system = UIFont.systemFont(ofSize: size, weight: weight)
        let font = system.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? system
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
    }
}

extension Font {
    /// The serif: titles and numbers.
    static func look(_ style: Font.TextStyle, _ weight: Font.Weight = .bold) -> Font {
        .system(style, design: .serif, weight: weight)
    }
}

enum Greeting {
    static func now(_ date: Date = .now) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        case 17..<22: "Good evening"
        default: "Up late?"
        }
    }
}

// MARK: - Surfaces

/// The background behind every screen.
struct Paper: View {
    init() {}

    var body: some View { Look.paper.ignoresSafeArea() }
}

private struct LookCard: ViewModifier {
    let padding: CGFloat
    let lifted: Bool
    @Environment(\.colorScheme) private var scheme

    init(padding: CGFloat, lifted: Bool) {
        self.padding = padding
        self.lifted = lifted
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Look.radius, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if lifted, scheme == .light {
                    shape.fill(Look.surface).shadow(color: .black.opacity(0.06), radius: 10, y: 5)
                } else {
                    shape.fill(Look.surface)
                }
            }
            .overlay(shape.strokeBorder(Look.hairline, lineWidth: 0.5))
    }
}

extension View {
    /// Content on a card.
    func lookCard(_ padding: CGFloat = 16, lifted: Bool = true) -> some View {
        modifier(LookCard(padding: padding, lifted: lifted))
    }

    /// A roomy text field.
    func lookField() -> some View {
        font(.body)
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(Look.fill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// Keeps content readable on a wide screen: centered, not wider than this.
    func readableWidth(_ width: CGFloat = 640) -> some View {
        frame(maxWidth: width).frame(maxWidth: .infinity)
    }

    /// A list or form on paper.
    func lookList() -> some View {
        scrollContentBackground(.hidden).background(Paper())
    }

    /// The way out of a sheet, in the same corner on every one.
    func closeButton(_ dismiss: DismissAction) -> some View {
        toolbar {
            ToolbarItem(placement: .topBarTrailing) { CloseButton { dismiss() } }
        }
    }
}

/// The system's round X on iOS 26; "Close" before it.
struct CloseButton: View {
    let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            Button(role: .close, action: action)
        } else {
            Button("Close", action: action).font(.headline)
        }
    }
}

/// A list on paper, its rows on the same surface as cards.
struct LookList<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        List {
            Group { content }.listRowBackground(Look.surface)
        }
        .lookList()
    }
}

/// The same, for things to fill in.
struct LookForm<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        Form {
            Group { content }.listRowBackground(Look.surface)
        }
        .lookList()
    }
}

/// A section's title in a list.
struct ListHeading: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.look(.title3))
            .foregroundStyle(Color.primary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

struct ListSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        Section { content } header: { ListHeading(title) }
    }
}

/// A list of rows on one card, with a hairline between them.
struct RowsCard<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let row: (Item) -> Row

    init(_ items: [Item], @ViewBuilder row: @escaping (Item) -> Row) {
        self.items = items
        self.row = row
    }

    var body: some View {
        // Lazy: some lists run to hundreds of rows.
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id {
                    Divider().padding(.leading, 16)
                }
                row(item)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // A shadow under a very tall card costs more than it shows.
        .lookCard(0, lifted: items.count <= 20)
    }
}

// MARK: - Words

/// A section's title, with room for one small button.
struct LookHeading<Trailing: View>: View {
    let text: String
    let trailing: Trailing

    init(_ text: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.text = text
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(text)
                .font(.look(.title2))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Look.accent)
        }
    }
}

/// A title over its content.
struct LookSection<Trailing: View, Content: View>: View {
    let title: String
    let trailing: Trailing
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LookHeading(title) { trailing }
            content
        }
    }
}

/// A quiet note on a screen: "Can't reach Paul's TV right now."
struct LookNotice: View {
    let text: String
    let symbol: String

    init(_ text: String, symbol: String = "wifi.exclamationmark") {
        self.text = text
        self.symbol = symbol
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Look.warn)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Look.warn.opacity(0.13), in: RoundedRectangle(cornerRadius: Look.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// An empty place: a moon, and what will show here.
struct LookEmpty: View {
    let title: String
    let text: String

    init(_ title: String, _ text: String) {
        self.title = title
        self.text = text
    }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Crescent().fill(Look.gold).frame(width: 46, height: 46)
                Sparkle().fill(Look.gold).frame(width: 13, height: 13).offset(x: 30, y: -18)
                Sparkle().fill(Look.gold).frame(width: 8, height: 8).offset(x: 36, y: 8)
            }
            .padding(.bottom, 4)
            .accessibilityHidden(true)
            Text(title).font(.look(.title3))
            Text(text)
                .font(.callout)
                .foregroundStyle(Look.quiet)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Buttons

struct LookButtonStyle: ButtonStyle {
    enum Kind { case main, quiet, cream, veil }

    let kind: Kind
    /// Beside something, as wide as its words; otherwise across the screen.
    let small: Bool

    @Environment(\.isEnabled) private var isEnabled

    init(_ kind: Kind, small: Bool) {
        self.kind = kind
        self.small = small
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(small ? .subheadline.weight(.semibold) : .headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, small ? 16 : 20)
            .padding(.vertical, small ? 7 : 10)
            .frame(maxWidth: small ? nil : .infinity, minHeight: small ? 38 : 52)
            .foregroundStyle(ink)
            .tint(ink)
            .background(ground, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
            .contentShape(Capsule())
    }

    private var ink: Color {
        switch kind {
        case .main: .white
        case .quiet: .primary
        case .cream: Look.night
        case .veil: Look.cream
        }
    }

    private var ground: Color {
        switch kind {
        case .main: Look.plum
        case .quiet: Look.fill
        case .cream: Look.cream
        case .veil: .white.opacity(0.16)
        }
    }
}

extension ButtonStyle where Self == LookButtonStyle {
    /// The one button a screen is about.
    static var main: LookButtonStyle { LookButtonStyle(.main, small: false) }
    static var quiet: LookButtonStyle { LookButtonStyle(.quiet, small: false) }
    static var mainSmall: LookButtonStyle { LookButtonStyle(.main, small: true) }
    static var quietSmall: LookButtonStyle { LookButtonStyle(.quiet, small: true) }
    /// On the night sky.
    static var cream: LookButtonStyle { LookButtonStyle(.cream, small: false) }
    static var creamSmall: LookButtonStyle { LookButtonStyle(.cream, small: true) }
    static var veil: LookButtonStyle { LookButtonStyle(.veil, small: false) }
    static var veilSmall: LookButtonStyle { LookButtonStyle(.veil, small: true) }
}

/// A card that gives a little under a finger.
struct PressStyle: ButtonStyle {
    init() {}

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
}

/// A round symbol with its word under it: the small things a page can do.
struct RoundButton: View {
    let label: String
    let symbol: String
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 48

    init(_ label: String, symbol: String, action: @escaping () -> Void) {
        self.label = label
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .frame(width: min(size, 72), height: min(size, 72))
                    .background(Look.surface, in: Circle())
                    .overlay(Circle().strokeBorder(Look.hairline, lineWidth: 0.5))
                Text(label).font(.footnote.weight(.medium))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.press)
    }
}

// MARK: - Progress

/// How far along something is, with the number inside.
struct LookRing: View {
    let value: Double
    let label: String
    let tint: Color

    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 44

    init(_ value: Double, label: String? = nil, tint: Color = Look.accent) {
        self.value = min(max(value, 0), 1)
        self.label = label ?? "\(Int(min(max(value, 0), 1) * 100))"
        self.tint = tint
    }

    var body: some View {
        ZStack {
            Circle().stroke(Look.fill, lineWidth: 4.5)
            Circle()
                .trim(from: 0, to: max(value, 0.005))
                .stroke(tint, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.5), value: value)
            Text(label)
                .font(.look(.footnote))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(7)
        }
        .padding(2.25)
        .frame(width: min(size, 76), height: min(size, 76))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Int(value * 100)) percent")
    }
}

// MARK: - Posters

/// A poster with soft corners, as wide as it's told or as its place allows.
struct LookPoster: View {
    let path: String?
    let symbol: String
    let width: CGFloat?

    init(_ path: String?, symbol: String = "film", width: CGFloat? = nil) {
        self.path = path
        self.symbol = symbol
        self.width = width
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min((width ?? 110) * 0.12, 14), style: .continuous)
        Color.clear
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay { PosterImage(path: path, symbol: symbol) }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Look.hairline, lineWidth: 0.5))
            .frame(width: width)
            .accessibilityHidden(true)
    }
}

/// A row that runs to the screen's edges.
struct Shelf<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) { content }
                .padding(.horizontal, 20)
        }
        .scrollClipDisabled()
        // The screen's own margins, given back.
        .padding(.horizontal, -20)
    }
}

/// The name over the foot of a title's picture.
struct TitleHero: View {
    let title: String
    let facts: String

    init(title: String, facts: String) {
        self.title = title
        self.facts = facts
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.look(.largeTitle))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !facts.isEmpty {
                Text(facts)
                    .font(.subheadline)
                    .foregroundStyle(Look.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 262)
    }
}

/// The wide picture behind the top of a title's page, melting into the paper.
/// Until it loads, or without one, the poster stands in.
struct TitlePicture: View {
    let wide: String?
    let poster: String?
    /// The poster itself too, where a wide picture isn't coming.
    let showsPoster: Bool

    init(wide: String?, poster: String?, showsPoster: Bool = false) {
        self.wide = wide
        self.poster = poster
        self.showsPoster = showsPoster
    }

    var body: some View {
        Color.clear
            .frame(height: 330)
            .frame(maxWidth: .infinity)
            .overlay {
                if let wide {
                    PosterImage(path: wide, symbol: "photo").transition(.opacity)
                } else {
                    PosterImage(path: poster, symbol: "photo").blur(radius: 24, opaque: true)
                }
            }
            .clipped()
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: Look.paper.opacity(0), location: 0.4),
                        .init(color: Look.paper.opacity(0.75), location: 0.76),
                        .init(color: Look.paper, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottom) {
                if showsPoster, wide == nil {
                    LookPoster(poster, width: 112)
                        .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
                        .padding(.bottom, 76)
                }
            }
            .animation(.easeOut(duration: 0.3), value: wide)
            .accessibilityHidden(true)
    }
}

// MARK: - The night

/// A four-point star.
struct Sparkle: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let kx = rect.width * 0.067, ky = rect.height * 0.067
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: c.y), control: CGPoint(x: c.x + kx, y: c.y - ky))
        p.addQuadCurve(to: CGPoint(x: c.x, y: rect.maxY), control: CGPoint(x: c.x + kx, y: c.y + ky))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: c.y), control: CGPoint(x: c.x - kx, y: c.y + ky))
        p.addQuadCurve(to: CGPoint(x: c.x, y: rect.minY), control: CGPoint(x: c.x - kx, y: c.y - ky))
        p.closeSubpath()
        return p
    }
}

struct Crescent: Shape {
    func path(in rect: CGRect) -> Path {
        let size = min(rect.width, rect.height)
        let bite = CGRect(x: rect.minX + size * 0.26, y: rect.minY - size * 0.06, width: size * 0.88, height: size * 0.88)
        return Path(ellipseIn: CGRect(x: rect.minX, y: rect.minY, width: size, height: size))
            .subtracting(Path(ellipseIn: bite))
    }
}

private struct Hills: Shape {
    /// How high the first slope stands, of the whole height.
    let rise: CGFloat

    init(rise: CGFloat) {
        self.rise = rise
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: 0, y: h * (1 - rise * 0.55)))
        p.addCurve(
            to: CGPoint(x: w * 0.55, y: h * (1 - rise * 0.6)),
            control1: CGPoint(x: w * 0.18, y: h * (1 - rise * 1.2)), control2: CGPoint(x: w * 0.38, y: h * (1 - rise * 1.05)))
        p.addCurve(
            to: CGPoint(x: w, y: h * (1 - rise * 0.8)),
            control1: CGPoint(x: w * 0.72, y: h * (1 - rise * 0.2)), control2: CGPoint(x: w * 0.88, y: h * (1 - rise * 0.75)))
        p.addLine(to: CGPoint(x: w, y: h))
        p.addLine(to: CGPoint(x: 0, y: h))
        p.closeSubpath()
        return p
    }
}

/// A purple night: a moon on the right, a few stars, hills along the bottom.
/// The same evening by day and by night.
struct NightSky: View {
    let moon: CGFloat
    let rise: CGFloat

    init(moon: CGFloat = 52, rise: CGFloat = 0.22) {
        self.moon = moon
        self.rise = rise
    }

    var body: some View {
        GeometryReader { place in
            let edge = place.size.width - moon * 0.45
            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [Color(red: 0.114, green: 0.063, blue: 0.220), Color(red: 0.290, green: 0.145, blue: 0.376),
                             Color(red: 0.427, green: 0.227, blue: 0.471)],
                    startPoint: .top, endPoint: .bottom)
                Crescent().fill(Look.gold).frame(width: moon, height: moon).offset(x: edge - moon, y: moon * 0.4)
                star(0.3).offset(x: edge - moon * 1.55, y: moon * 0.38)
                star(0.2).offset(x: edge - moon * 1.35, y: moon * 1.35)
                star(0.25).offset(x: edge - moon * 0.02, y: moon * 1.55)
                Hills(rise: rise).fill(Color(red: 0.216, green: 0.110, blue: 0.310))
                Hills(rise: rise * 0.6).fill(Color(red: 0.157, green: 0.078, blue: 0.239)).scaleEffect(x: -1)
            }
        }
        .accessibilityHidden(true)
    }

    private func star(_ part: CGFloat) -> some View {
        Sparkle().fill(Color(red: 0.906, green: 0.812, blue: 0.561)).frame(width: moon * part, height: moon * part)
    }
}

/// The one card that says how things are. Its words keep clear of the moon.
struct NightCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
            .foregroundStyle(Look.cream)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { NightSky() }
            .clipShape(RoundedRectangle(cornerRadius: Look.radius, style: .continuous))
    }
}

/// An app's mark: a symbol under the moon.
struct LookMark: View {
    let symbol: String
    let size: CGFloat

    init(symbol: String, size: CGFloat = 88) {
        self.symbol = symbol
        self.size = size
    }

    var body: some View {
        NightSky(moon: size * 0.3, rise: 0.3)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(Look.cream)
                    .offset(y: size * 0.1)
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A channel's logo on a dark tile, where light and dark ones both show.
struct LogoTile: View {
    let path: String?
    let width: CGFloat

    init(_ path: String?, width: CGFloat = 64) {
        self.path = path
        self.width = width
    }

    var body: some View {
        PosterImage(path: path, symbol: "tv", fit: true)
            .frame(width: width, height: width * 0.7)
            .background(Color(red: 0.25, green: 0.21, blue: 0.29))
            .environment(\.colorScheme, .dark)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A search field inside a screen, with a way to clear it.
struct LookSearchField: View {
    let label: String
    @Binding var text: String
    let searching: Bool

    init(_ label: String, text: Binding<String>, searching: Bool = false) {
        self.label = label
        _text = text
        self.searching = searching
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Look.quiet)
                .accessibilityHidden(true)
            TextField(label, text: $text)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if searching {
                ProgressView()
            } else if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Look.quiet)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.press)
                // A full-size target without making the field taller.
                .padding(-11)
                .accessibilityLabel("Clear")
            }
        }
        .lookField()
    }
}
