import SwiftUI
import AppKit
import GuitarKit

/// Light or dark, or follow macOS.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "Match System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

extension Color {
    /// A color with one value for light mode and one for dark mode.
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

/// Which wood the fretboard is drawn in. Independent of the app's light or dark appearance.
enum FretboardShade: String, CaseIterable, Identifiable {
    case light, dark
    var id: String { rawValue }
    var title: String { self == .light ? "Light (maple)" : "Dark (espresso)" }
    var palette: FretboardPalette { self == .light ? .maple : .espresso }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

/// Fretboard colors and the Forest finger colors that sit on it.
struct FretboardPalette: Hashable {
    let fill: Color
    let grain: Color
    let inlay: Color
    let fret: Color
    let nut: Color
    let string: Color
    let muted: Color
    /// Finger 1 (index) to 4 (pinky): pine green, gold, rust, lake blue.
    let fingers: [Color]
    let fingerText: [Color]
    let barre: Color
    let barreOpacity: Double
    let rootRing: Color
    let dotStroke: Color

    /// Chord-step colors in the Forest family, each clearly different: root pine, 2nd/9th gold,
    /// 3rd rust, 4th/11th sage, 5th lake blue, 6th/13th plum, 7th bark. (fill, text) per step 1...7.
    let steps: [(UInt32, UInt32)]

    func degreeColor(_ degree: Int) -> Color { Color(hex: steps[Self.slot(degree)].0) }
    func degreeText(_ degree: Int) -> Color { Color(hex: steps[Self.slot(degree)].1) }
    private static func slot(_ degree: Int) -> Int { (max(degree, 1) - 1) % 7 }

    static func == (a: FretboardPalette, b: FretboardPalette) -> Bool { a.fill == b.fill && a.barre == b.barre }
    func hash(into h: inout Hasher) { h.combine(fill); h.combine(barre) }

    static let maple = FretboardPalette(
        fill: Color(hex: 0xF3E4C3), grain: Color(hex: 0xDCC59A), inlay: Color(hex: 0x2A2520),
        fret: Color(hex: 0x8F959E), nut: Color(hex: 0xFBF6EA), string: Color(hex: 0x6E675C),
        muted: Color(hex: 0x5E5348),
        fingers: [Color(hex: 0x2D6A4F), Color(hex: 0xE9C46A), Color(hex: 0xBC4B26), Color(hex: 0x577590)],
        fingerText: [.white, Color(hex: 0x111111), .white, .white],
        barre: Color(hex: 0x2D6A4F), barreOpacity: 0.45,
        rootRing: Color(hex: 0x16181D), dotStroke: Color.black.opacity(0.35),
        steps: [(0x2D6A4F, 0xFFFFFF), (0xE9C46A, 0x111111), (0xBC4B26, 0xFFFFFF), (0xA3B18A, 0x111111),
                (0x577590, 0xFFFFFF), (0x6D597A, 0xFFFFFF), (0x8B5E34, 0xFFFFFF)])

    /// On dark wood the pine and bark are lightened so they don't sink into the board.
    static let espresso = FretboardPalette(
        fill: Color(hex: 0x33201A), grain: Color(hex: 0x1C110C), inlay: Color(hex: 0xEDE6D6),
        fret: Color(hex: 0xBFC3C9), nut: Color(hex: 0xF1EAD8), string: Color(hex: 0xDCD7CC),
        muted: Color(hex: 0xDCD7CC),
        fingers: [Color(hex: 0x52B788), Color(hex: 0xE9C46A), Color(hex: 0xE07A4F), Color(hex: 0x8FB3CF)],
        fingerText: [Color(hex: 0x111111), Color(hex: 0x111111), Color(hex: 0x111111), Color(hex: 0x111111)],
        barre: Color(hex: 0x52B788), barreOpacity: 0.5,
        rootRing: Color(hex: 0xF1EAD8), dotStroke: Color.white.opacity(0.35),
        steps: [(0x52B788, 0x111111), (0xE9C46A, 0x111111), (0xE07A4F, 0x111111), (0xB5C99A, 0x111111),
                (0x8FB3CF, 0x111111), (0xB392AC, 0x111111), (0xC48A55, 0x111111)])
}

/// Frost Glass: cool neutral surfaces (dark mode: black ground, near-black panels), one blue accent, and a color per chord step.
enum Theme {
    // Surfaces
    static let background = Color.adaptive(light: 0xF4F5F8, dark: 0x000000)
    static let panel = Color.adaptive(light: 0xFFFFFF, dark: 0x141416)
    static let panelStroke = Color.adaptive(light: 0xDADDE4, dark: 0x26262A)
    static let control = Color.adaptive(light: 0xFFFFFF, dark: 0x1C1C1F)
    /// Dark mode's sidebar, a step above the black page.
    static let sidebarDark = Color(red: 11/255, green: 11/255, blue: 12/255)
    static let controlHover = Color.adaptive(light: 0xECEEF2, dark: 0x2A2A2E)

    // Text
    static let textPrimary = Color.adaptive(light: 0x16181D, dark: 0xF5F5F7)
    static let textSecondary = Color.adaptive(light: 0x5E6470, dark: 0xA1A1A6)
    static let textTertiary = Color.adaptive(light: 0x8C929E, dark: 0x76767B)
    static let controlText = Color.adaptive(light: 0x3A3F49, dark: 0xE5E5EA)

    // Accent (also the root color)
    static let accent = Color.adaptive(light: 0x2F6BFF, dark: 0x0A84FF)
    static let onAccent = Color.white
    /// Text drawn on a colored note dot.
    static let dotText = Color.adaptive(light: 0xFFFFFF, dark: 0x0B0B0C)

    // Chord-step colors
    static let third = Color.adaptive(light: 0xE0457B, dark: 0xFF375F)
    static let fifth = Color.adaptive(light: 0x13A58A, dark: 0x30D158)
    static let seventh = Color.adaptive(light: 0x7A5AF8, dark: 0xBF5AF2)
    static let second = Color.adaptive(light: 0xE8890C, dark: 0xFF9F0A)
    static let fourth = Color.adaptive(light: 0xB58B00, dark: 0xFFD60A)
    static let sixth = Color.adaptive(light: 0x0F8FC7, dark: 0x64D2FF)

    /// The color for a chord or scale step, by degree (1 = root, 3 = third, 9 = ninth ...).
    static func degreeColor(_ degree: Int) -> Color {
        switch (max(degree, 1) - 1) % 7 + 1 {
        case 1: return accent
        case 2: return second
        case 3: return third
        case 4: return fourth
        case 5: return fifth
        case 6: return sixth
        default: return seventh
        }
    }

    // Fretboard
    static let boardFill = Color.adaptive(light: 0xFFFFFF, dark: 0x141416)
    static let fretWire = Color.adaptive(light: 0xC9CDD6, dark: 0x48484A)
    static let string = Color.adaptive(light: 0x8C929E, dark: 0x8E8E93)
    static let inlay = Color.adaptive(light: 0xE6E9EF, dark: 0x26262A)
    static let nut = Color.adaptive(light: 0x16181D, dark: 0xF5F5F7)
    static let muted = Color.adaptive(light: 0x5E6470, dark: 0xA1A1A6)
    static let rangeTint = Color.adaptive(light: 0x2F6BFF, dark: 0x0A84FF).opacity(0.08)

    static func tierColor(_ tier: Int) -> Color {
        switch tier {
        case 1: return fifth
        case 2: return accent
        case 3: return second
        default: return seventh
        }
    }
}

/// A frosted rounded panel used for cards and sections.
struct GlassPanel: ViewModifier {
    var cornerRadius: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.panel.opacity(0.82))
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.05), radius: 10, y: 4)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.panelStroke, lineWidth: 1)
            )
    }
}

extension View {
    func glassPanel(cornerRadius: CGFloat = 18) -> some View {
        modifier(GlassPanel(cornerRadius: cornerRadius))
    }
}

/// A rounded selectable button with a sliding highlight.
struct Chip: View {
    let title: String
    let isSelected: Bool
    var namespace: Namespace.ID? = nil
    var highlightID: String = "chip"
    var minWidth: CGFloat = 0
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(isSelected ? Theme.onAccent : Theme.controlText)
                .padding(.horizontal, 12)
                .frame(minWidth: minWidth, minHeight: 34)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                    if isSelected {
                        if let namespace {
                            shape.fill(Theme.accent).matchedGeometryEffect(id: highlightID, in: namespace)
                        } else {
                            shape.fill(Theme.accent)
                        }
                    } else {
                        shape.fill(hovering ? Theme.controlHover : Theme.control)
                            .overlay(shape.strokeBorder(Theme.panelStroke))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}


/// Lays children out left to right, wrapping to a new row when one doesn't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { y += rowHeight + spacing; x = 0; rowHeight = 0 }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { y += rowHeight + spacing; x = bounds.minX; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
