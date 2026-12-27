import SwiftUI

/// my2b.ai's Docs-page look (ui/tokens.css), in native SwiftUI: warm
/// parchment in light, warm near-black in dark, one ember accent used
/// sparingly, serif titles, mono labels, nearly square chips, a faint grain.
public struct Palette: Equatable, Sendable {
    public var bg: Color
    public var surface: Color
    public var elevated: Color
    public var text: Color
    public var secondary: Color
    public var tertiary: Color
    public var accent: Color
    /// Accent for text: passes WCAG AA on bg and surface.
    public var accentText: Color
    public var onAccent: Color
    public var border: Color
    public var ok: Color
    public var warn: Color
    public var bad: Color
    public var agent: Color
    public var grain: Double

    public static let parchment = Palette(
        bg: Color(hex: 0xd9d2c4), surface: Color(hex: 0xd0c9bb), elevated: Color(hex: 0xc7c0b2),
        text: Color(hex: 0x1a1a1f), secondary: Color(hex: 0x3d3830), tertiary: Color(hex: 0x6a6358),
        accent: Color(hex: 0xc94518), accentText: Color(hex: 0x8f300e), onAccent: Color(hex: 0xfbf8f2),
        border: Color(hex: 0x1a1a1f).opacity(0.08), ok: Color(hex: 0x2e6b2a), warn: Color(hex: 0x8a4a00), bad: Color(hex: 0xa52020),
        agent: Color(hex: 0x1565c0), grain: 0.025)

    public static let ember = Palette(
        bg: Color(hex: 0x12110f), surface: Color(hex: 0x2a2927), elevated: Color(hex: 0x3c3b39),
        text: Color(hex: 0xd8d4cb), secondary: Color(hex: 0x908b82), tertiary: Color(hex: 0x78736b),
        accent: Color(hex: 0xe8572a), accentText: Color(hex: 0xef6a3f), onAccent: Color(hex: 0x12110f),
        border: Color(hex: 0xd8d4cb).opacity(0.06), ok: Color(hex: 0x7fbf7a), warn: Color(hex: 0xf0a24a), bad: Color(hex: 0xef5350),
        agent: Color(hex: 0x6ea8e8), grain: 0.035)

    public static func forScheme(_ s: ColorScheme) -> Palette { s == .dark ? .ember : .parchment }
}

public enum ThemeChoice: String, CaseIterable, Identifiable, Sendable {
    case system, parchment, dark
    public var id: String { rawValue }
    public var label: String {
        switch self { case .system: return "Follow the system"; case .parchment: return "Parchment"; case .dark: return "Dark" }
    }
    public var scheme: ColorScheme? {
        switch self { case .system: return nil; case .parchment: return .light; case .dark: return .dark }
    }
}

public extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255, opacity: 1)
    }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.parchment }
public extension EnvironmentValues {
    var palette: Palette { get { self[PaletteKey.self] } set { self[PaletteKey.self] = newValue } }
}

/// The type scale: 12 / 14 / 16 / 20 / 28, plus the small mono label.
public enum VFont {
    public static let display = Font.system(size: 28, weight: .regular, design: .serif)
    public static let title = Font.system(size: 20, weight: .regular, design: .serif)
    public static let body = Font.system(size: 16)
    public static let meta = Font.system(size: 14)
    public static let caption = Font.system(size: 12)
    public static let label = Font.system(size: 11, weight: .medium, design: .monospaced)
}

/// Applies the chosen theme and hands the palette to every view below.
public struct Themed: ViewModifier {
    @Environment(\.colorScheme) var scheme
    let choice: ThemeChoice
    public init(_ choice: ThemeChoice) { self.choice = choice }
    public func body(content: Content) -> some View {
        let p = Palette.forScheme(choice.scheme ?? scheme)
        content
            .environment(\.palette, p)
            .tint(p.accentText)
            .preferredColorScheme(choice.scheme)
    }
}

/// The parchment page: background color plus a faint, fixed grain.
public struct PageBackground: View {
    @Environment(\.palette) var p
    public init() {}
    public var body: some View {
        p.bg.overlay(Grain(opacity: p.grain)).ignoresSafeArea()
    }
}

struct Grain: View {
    let opacity: Double
    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: true) { ctx, size in
            var rng = SplitMix(seed: 0x5eed)
            let n = Int(size.width * size.height / 90)
            for _ in 0..<min(n, 12000) {
                let x = Double(rng.next() % UInt64(max(1, size.width)))
                let y = Double(rng.next() % UInt64(max(1, size.height)))
                let dark = rng.next() % 2 == 0
                ctx.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(dark ? .black : .white))
            }
        }
        .opacity(opacity * 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}

/// A small, nearly square count badge (Docs chips are never pills).
public struct CountBadge: View {
    @Environment(\.palette) var p
    let count: Int
    let strong: Bool
    public init(_ count: Int, strong: Bool) { self.count = count; self.strong = strong }
    public var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(strong ? p.onAccent : p.secondary)
            .background(RoundedRectangle(cornerRadius: 2).fill(strong ? p.accent : p.elevated))
            .accessibilityLabel(strong ? "\(count) \(count == 1 ? "mention" : "mentions")" : "\(count) unread")
    }
}

/// The Docs page's small uppercase mono label.
public struct MonoLabel: View {
    @Environment(\.palette) var p
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text.uppercased()).font(VFont.label).tracking(0.9).foregroundStyle(p.tertiary)
    }
}
