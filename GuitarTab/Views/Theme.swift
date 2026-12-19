import SwiftUI

/// Colors and shared styling for the whole app.
enum Theme {
    static let background = LinearGradient(
        colors: [Color(red: 0.07, green: 0.07, blue: 0.10), Color(red: 0.10, green: 0.09, blue: 0.14)],
        startPoint: .top, endPoint: .bottom)

    static let panel = Color.white.opacity(0.045)
    static let panelStroke = Color.white.opacity(0.08)

    static let amber = Color(red: 1.00, green: 0.71, blue: 0.24)
    static let coral = Color(red: 1.00, green: 0.42, blue: 0.33)
    static let mint = Color(red: 0.35, green: 0.92, blue: 0.70)
    static let accentGradient = LinearGradient(colors: [amber, coral], startPoint: .topLeading, endPoint: .bottomTrailing)

    static let textPrimary = Color.white.opacity(0.94)
    static let textSecondary = Color.white.opacity(0.56)
    static let textTertiary = Color.white.opacity(0.32)

    // Fretboard
    static let boardTop = Color(red: 0.13, green: 0.11, blue: 0.10)
    static let boardBottom = Color(red: 0.08, green: 0.07, blue: 0.07)
    static let fretWire = Color(red: 0.78, green: 0.76, blue: 0.72)
    static let nut = Color(red: 0.93, green: 0.91, blue: 0.86)
    static let string = Color(red: 0.82, green: 0.80, blue: 0.76)
    static let inlay = Color.white.opacity(0.14)
    static let rangeTint = Color(red: 0.35, green: 0.62, blue: 1.0).opacity(0.10)

    static func tierColor(_ tier: Int) -> Color {
        switch tier {
        case 1: return mint
        case 2: return Color(red: 0.45, green: 0.72, blue: 1.0)
        case 3: return amber
        default: return Color(red: 0.86, green: 0.45, blue: 1.0)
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
                    .fill(Theme.panel)
                    .background(.ultraThinMaterial.opacity(0.35), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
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

/// A pill-shaped selectable chip with a sliding highlight.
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
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium, design: .rounded))
                .foregroundStyle(isSelected ? Color.black.opacity(0.85) : Theme.textPrimary.opacity(hovering ? 1 : 0.78))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(minWidth: minWidth)
                .background {
                    if isSelected {
                        if let namespace {
                            Capsule().fill(Theme.accentGradient)
                                .matchedGeometryEffect(id: highlightID, in: namespace)
                        } else {
                            Capsule().fill(Theme.accentGradient)
                        }
                    } else {
                        Capsule().fill(Color.white.opacity(hovering ? 0.09 : 0.04))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}
