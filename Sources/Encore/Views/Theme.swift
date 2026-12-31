import AppKit
import EncoreCore
import SwiftUI

// MARK: Colour

/// One accent over neutral surfaces: it marks what is selected, live or draggable, and nothing else
enum Theme: String, CaseIterable, Identifiable {
    case blue, orange, green, graphite
    var id: Self { self }
    var name: String { rawValue.capitalized }

    func signal(_ scheme: ColorScheme) -> Color {
        let (light, dark) = switch self {
        case .blue: (0x0071E3, 0x2F8FFF)
        case .orange: (0xD4570A, 0xFF8A3D)
        case .green: (0x248A3D, 0x34C15A)
        case .graphite: (0x515156, 0x98989F)
        }
        return Color(hex: scheme == .dark ? dark : light)
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }
    var name: String { rawValue.capitalized }
    var native: NSAppearance? { self == .system ? nil : NSAppearance(named: self == .dark ? .darkAqua : .aqua) }
}

struct Palette {
    var canvas: Color
    /// Behind the earbuds, lit from above
    var stage: LinearGradient
    var tile: Color
    /// Set into a tile, for rows of settings
    var well: Color
    /// Supporting text. At least 4.5:1 on every surface, which the system's own secondary style isn't
    var secondary: Color
    /// The same, on the stage
    var stageSecondary: Color
    /// Gridlines, separators and empty tracks
    var hairline: Color
    var signal: Color

    init(_ theme: Theme, _ scheme: ColorScheme) {
        let isDark = scheme == .dark
        func pick(_ light: Int, _ dark: Int) -> Color { Color(hex: isDark ? dark : light) }
        canvas = pick(0xE8E8EB, 0x121214)
        stage = LinearGradient(colors: [pick(0xDCDDE1, 0x3A3B40), pick(0xC6C8CE, 0x1F2023)], startPoint: .top, endPoint: .bottom)
        tile = pick(0xFFFFFF, 0x212124)
        well = pick(0xF4F4F6, 0x2B2B2F)
        secondary = pick(0x65656B, 0xA6A6AD)
        stageSecondary = pick(0x4C4D52, 0xB4B4BB)
        hairline = Color.primary.opacity(isDark ? 0.12 : 0.09)
        signal = theme.signal(scheme)
    }
}

extension EnvironmentValues {
    @Entry var palette = Palette(.blue, .light)
    /// The corner radius of the surface a view sits on
    @Entry var cornerRadius: CGFloat = Metrics.window
}

extension Color {
    init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: Shape

enum Metrics {
    static let window: CGFloat = 28
    /// Between tiles, and between the window and its tiles
    static let gap: CGFloat = 8
    /// From a tile's edge to its content
    static let inset: CGFloat = 16
    /// From a tile's edge to a round button in its corner: 20 less 6 is the button's own radius of 14
    static let corner: CGFloat = 6
}

/// A surface whose corners share a centre with its parent's: its radius is the parent's less the gap between them
private struct Concentric: ViewModifier {
    @Environment(\.cornerRadius) private var parent
    let gap: CGFloat
    let fill: AnyShapeStyle

    func body(content: Content) -> some View {
        let radius = max(parent - gap, 6)
        content
            .environment(\.cornerRadius, radius)
            .background(fill, in: .rect(cornerRadius: radius, style: .continuous))
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    func concentric(gap: CGFloat = Metrics.gap, fill: some ShapeStyle) -> some View { modifier(Concentric(gap: gap, fill: AnyShapeStyle(fill))) }
}

// MARK: Motion

/// Fast away, long soft landing. Only plays when something changed
@MainActor
enum Motion {
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var out: Animation { isReduced ? .linear(duration: 0.15) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.55) }
    static func stagger(_ index: Int, by step: Double = 0.035) -> Animation { isReduced ? out : out.delay(Double(index) * step) }
}

private struct Reveal: ViewModifier {
    let index: Int
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .offset(y: isShown || Motion.isReduced ? 0 : 6)
            .onAppear { withAnimation(Motion.stagger(index + 1, by: 0.05)) { isShown = true } }
    }
}

extension View {
    /// Arrives in order after the panel it belongs to has opened
    func reveal(_ index: Int) -> some View { modifier(Reveal(index: index)) }
}

/// Liquid Glass without the theme colour, for everything that isn't the main action
struct QuietGlass: ButtonStyle {
    var isRound = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.primary.opacity(isEnabled ? 1 : 0.35))
            .padding(.horizontal, isRound ? 0 : 12)
            .frame(width: isRound ? 28 : nil, height: 28)
            .contentShape(.capsule)
            .glassEffect(.regular.interactive(isEnabled), in: .capsule)
    }
}

extension ButtonStyle where Self == QuietGlass {
    static var quiet: QuietGlass { QuietGlass() }
    static var quietRound: QuietGlass { QuietGlass(isRound: true) }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.985 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.3), value: configuration.isPressed)
    }
}

// MARK: Type

/// macOS sizes: 13 pt body, 11 pt captions. Changing numbers always use monospaced digits
extension Font {
    static let heading = Font.system(size: 17, weight: .semibold)
    static let tile = Font.system(size: 13, weight: .semibold)
    static let detail = Font.system(size: 11)
    static let figure = Font.system(size: 28, weight: .semibold).monospacedDigit()
}

// MARK: Icons and files

/// The glyphs in Resources/Icons, drawn as templates so they take the text colour
struct Icon: View {
    let name: String
    var size: CGFloat = 20

    init(_ name: String, size: CGFloat = 20) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image(nsImage: Self.image(name, size: size)).renderingMode(.template).accessibilityHidden(true)
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor static func image(_ name: String, size: CGFloat) -> NSImage {
        let key = "\(name)@\(size)"
        if let image = cache[key] { return image }
        let image = Assets.url("Icons/\(name).svg").flatMap(NSImage.init(contentsOf:)) ?? NSImage()
        image.size = NSSize(width: size, height: size)
        image.isTemplate = true
        cache[key] = image
        return image
    }
}

enum Assets {
    /// Inside the app bundle; the source folder when run straight from the build directory
    static func url(_ path: String) -> URL? {
        let roots = [Bundle.main.resourceURL, URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")]
        return roots.compactMap { $0?.appendingPathComponent(path) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
