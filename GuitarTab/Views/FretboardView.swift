import SwiftUI
import GuitarKit

/// A note dot drawn on the fretboard or a chord diagram.
struct FretMarker: Identifiable, Hashable {
    enum Status: Hashable { case idle, glowing, dimmed, played }

    let string: Int
    let fret: Int
    let label: String
    /// Chord or scale degree (1 = root, 3 = third ...). Sets the dot's color.
    var degree: Int = 1
    /// Fretting finger (1-4). When set, the dot uses the Forest finger color instead of the step color.
    var finger: Int? = nil
    var isOpen = false
    var state: Status = .idle

    var isRoot: Bool { degree == 1 }

    var id: String { "\(string)-\(fret)" }
}

/// Geometry shared by the fretboard canvas and its overlays.
struct FretboardLayout {
    let size: CGSize
    let strings: Int
    let frets: Int
    let leftHanded: Bool

    let gutter: CGFloat = 58
    let trailing: CGFloat = 10
    let topInset: CGFloat = 8
    let bottomInset: CGFloat = 30

    var board: CGRect {
        CGRect(x: gutter, y: topInset, width: size.width - gutter - trailing, height: size.height - topInset - bottomInset)
    }

    var stringSpacing: CGFloat { board.height / CGFloat(strings) }

    /// x of fret wire `f` (0 = nut). Blends real fret spacing with even spacing so high frets stay readable.
    func wireX(_ f: Int) -> CGFloat {
        let n = Double(frets)
        let real = (1 - pow(2, -Double(f) / 12)) / (1 - pow(2, -n / 12))
        let even = Double(f) / n
        let t = 0.55 * real + 0.45 * even
        return mirror(board.minX + CGFloat(t) * board.width)
    }

    /// Center x of the space where fret `f` is played. Fret 0 sits just outside the nut.
    func noteX(_ f: Int) -> CGFloat {
        if f == 0 { return mirror(board.minX - 18) }
        return (wireX(f - 1) + wireX(f)) / 2
    }

    /// The highest string is drawn on top, like looking down at the guitar.
    func stringY(_ s: Int) -> CGFloat {
        let fromTop = strings - 1 - s
        return board.minY + stringSpacing * (CGFloat(fromTop) + 0.5)
    }

    func point(string: Int, fret: Int) -> CGPoint { CGPoint(x: noteX(fret), y: stringY(string)) }

    func mirror(_ x: CGFloat) -> CGFloat { leftHanded ? size.width - x : x }
}

/// Horizontal fretboard with chord or scale notes on it.
struct FretboardView: View {
    @Environment(AppSettings.self) private var settings
    let tuning: Tuning
    var fretCount: Int = 17
    var markers: [FretMarker]
    var barres: [Barre] = []
    var mutedStrings: Set<Int> = []
    var leftHanded = false
    /// A fret range to tint, used by Scale mode.
    var highlightRange: ClosedRange<Int>? = nil
    /// Off when Scale mode puts its range selector where the fret numbers go.
    var showFretNumbers = true

    var body: some View {
        let palette = settings.fretboardShade.palette
        GeometryReader { geo in
            let layout = FretboardLayout(size: geo.size, strings: tuning.stringCount, frets: fretCount, leftHanded: leftHanded)
            let dot = min(layout.stringSpacing * 0.78, 30)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(in: &context, layout: layout, palette: palette) }

                // String names and muted strings
                ForEach(0..<tuning.stringCount, id: \.self) { s in
                    Text(tuning.stringNames[s])
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .position(x: layout.mirror(10), y: layout.stringY(s))
                    if mutedStrings.contains(s) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(Theme.muted)
                            .position(x: layout.noteX(0), y: layout.stringY(s))
                            .transition(.scale.combined(with: .opacity))
                    }
                }

                // Fret numbers
                if showFretNumbers {
                    ForEach(1...fretCount, id: \.self) { f in
                        Text("\(f)")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(highlightRange?.contains(f) == true ? Theme.textPrimary : Theme.textSecondary)
                            .position(x: layout.noteX(f), y: layout.board.maxY + 16)
                    }
                }

                // Barres
                ForEach(barres) { barre in
                    let top = layout.stringY(barre.toString)
                    let bottom = layout.stringY(barre.fromString)
                    Capsule()
                        .fill(palette.barre.opacity(palette.barreOpacity))
                        .frame(width: dot * 0.62, height: bottom - top + dot * 0.62)
                        .position(x: layout.noteX(barre.fret), y: (top + bottom) / 2)
                        .transition(.opacity)
                }

                // Notes
                ForEach(markers) { marker in
                    NoteDot(marker: marker, diameter: dot, palette: palette)
                        .position(layout.point(string: marker.string, fret: marker.fret))
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.38, dampingFraction: 0.78), value: markers)
            .animation(.spring(response: 0.38, dampingFraction: 0.78), value: barres)
            .animation(.easeInOut(duration: 0.25), value: mutedStrings)
            .animation(.easeInOut(duration: 0.35), value: leftHanded)
            .animation(.easeInOut(duration: 0.3), value: settings.fretboardShade)
        }
    }

    private func draw(in context: inout GraphicsContext, layout: FretboardLayout, palette: FretboardPalette) {
        // The wood ends at the two outer E strings (with a hair for the string itself), so
        // its edge can't be mistaken for a string.
        let top = layout.stringY(tuning.stringCount - 1), bottom = layout.stringY(0)
        let board = CGRect(x: layout.board.minX, y: top - 3, width: layout.board.width, height: bottom - top + 6)
        let boardRect = CGRect(x: min(layout.wireX(0), layout.wireX(fretCount)), y: board.minY,
                               width: abs(layout.wireX(fretCount) - layout.wireX(0)), height: board.height)
        let boardPath = Path(roundedRect: boardRect, cornerRadius: 6)
        context.fill(boardPath, with: .color(palette.fill))

        // Wood grain: soft wavy lines along the neck, the same every time.
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func random() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) % 10_000) / 10_000
        }
        context.drawLayer { grainContext in
            grainContext.clip(to: boardPath)
            for _ in 0..<26 {
                let y = boardRect.minY + random() * boardRect.height
                var grain = Path()
                grain.move(to: CGPoint(x: boardRect.minX, y: y))
                grain.addCurve(to: CGPoint(x: boardRect.maxX, y: y + (random() - 0.5) * 4),
                               control1: CGPoint(x: boardRect.minX + boardRect.width * 0.3, y: y + (random() - 0.5) * 6),
                               control2: CGPoint(x: boardRect.minX + boardRect.width * 0.65, y: y + (random() - 0.5) * 6))
                grainContext.stroke(grain, with: .color(palette.grain.opacity(0.15 + Double(random()) * 0.3)),
                                    lineWidth: 0.8 + random() * 1.4)
            }
        }
        context.stroke(boardPath, with: .color(Theme.panelStroke), lineWidth: 1)

        // Selected range tint
        if let range = highlightRange, range.upperBound >= 1 {
            let lo = max(range.lowerBound, 1)
            let x1 = layout.wireX(lo - 1), x2 = layout.wireX(min(range.upperBound, fretCount))
            let rect = CGRect(x: min(x1, x2), y: board.minY, width: abs(x2 - x1), height: board.height)
            context.fill(Path(rect), with: .color(Theme.rangeTint))
        }

        // Inlays
        let singles = [3, 5, 7, 9, 15, 17, 19, 21]
        let inlayRadius = min(layout.stringSpacing * 0.18, 6)
        for f in singles where f <= fretCount {
            let c = CGPoint(x: layout.noteX(f), y: board.midY)
            context.fill(Path(ellipseIn: CGRect(x: c.x - inlayRadius, y: c.y - inlayRadius, width: inlayRadius * 2, height: inlayRadius * 2)), with: .color(palette.inlay))
        }
        for f in [12, 24] where f <= fretCount {
            for dy in [-layout.stringSpacing, layout.stringSpacing] {
                let c = CGPoint(x: layout.noteX(f), y: board.midY + dy)
                context.fill(Path(ellipseIn: CGRect(x: c.x - inlayRadius, y: c.y - inlayRadius, width: inlayRadius * 2, height: inlayRadius * 2)), with: .color(palette.inlay))
            }
        }

        // Frets
        for f in 1...fretCount {
            let x = layout.wireX(f)
            var wire = Path()
            wire.move(to: CGPoint(x: x, y: board.minY))
            wire.addLine(to: CGPoint(x: x, y: board.maxY))
            context.stroke(wire, with: .color(palette.fret), lineWidth: 2)
        }

        // Nut
        let nutX = layout.wireX(0)
        let nutRect = CGRect(x: nutX - 3, y: board.minY, width: 6, height: board.height)
        context.fill(Path(roundedRect: nutRect, cornerRadius: 2), with: .color(palette.nut))
        context.stroke(Path(roundedRect: nutRect, cornerRadius: 2), with: .color(Color.black.opacity(0.15)), lineWidth: 0.5)

        // Strings, drawn like real electric strings: true-to-scale gauges, plain steel on top,
        // round-wound nickel below, with a metallic sheen and a soft shadow on the wood.
        let x0 = min(nutX, layout.wireX(fretCount)) - 2
        let x1 = max(nutX, layout.wireX(fretCount))
        let scale = min(layout.stringSpacing / 30, 1.4) * 82   // px per inch of gauge
        for s in 0..<tuning.stringCount {
            let string = GuitarString.at(index: s, of: tuning.stringCount)
            let y = layout.stringY(s)
            let width = max(1.1, CGFloat(string.gauge) * scale)
            let rect = CGRect(x: x0, y: y - width / 2, width: x1 - x0, height: width)

            string.draw(in: &context, rect: rect, vertical: false)
        }
    }
}

/// One glowing note circle, colored by its chord step.
struct NoteDot: View {
    let marker: FretMarker
    let diameter: CGFloat
    var palette: FretboardPalette = .maple
    /// The finger number or note name, as a share of the dot.
    var labelScale: CGFloat = 0.42

    private var color: Color {
        if let finger = marker.finger, (1...4).contains(finger) { return palette.fingers[finger - 1] }
        return palette.degreeColor(marker.degree)
    }

    private var textColor: Color {
        if let finger = marker.finger, (1...4).contains(finger) { return palette.fingerText[finger - 1] }
        return palette.degreeText(marker.degree)
    }

    var body: some View {
        ZStack {
            if marker.isOpen {
                Circle().strokeBorder(color, lineWidth: 2)
                    .background(Circle().fill(palette.fill))
            } else {
                Circle().fill(color)
                Circle().strokeBorder(marker.isRoot ? palette.rootRing : palette.dotStroke, lineWidth: marker.isRoot ? 2 : 1)
            }
            Text(marker.label)
                .font(.system(size: diameter * labelScale, weight: .bold))
                .foregroundStyle(marker.isOpen ? color : textColor)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(2)
        }
        .frame(width: diameter, height: diameter)
        .overlay {
            // Already played in this run: a bright ring around the dot.
            if marker.state == .played {
                Circle().inset(by: -3).stroke(Theme.fifth, lineWidth: 3)
                    .shadow(color: Theme.fifth.opacity(0.7), radius: 4)
            }
        }
        .shadow(color: color.opacity(marker.state == .glowing ? 0.9 : 0), radius: marker.state == .glowing ? 14 : 0)
        .scaleEffect(marker.state == .glowing ? 1.18 : 1)
        .opacity(marker.state == .dimmed ? 0.35 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: marker.state)
    }
}

/// Gauges and finishes of a light electric set (.010-.046, plus .059 for a 7th string).
struct GuitarString {
    let gauge: Double
    let isWound: Bool

    /// Gauges from the highest string down.
    private static let set: [Double] = [0.010, 0.013, 0.017, 0.026, 0.036, 0.046, 0.059, 0.074]

    /// `index` counts from the lowest string (0), as the tuning does.
    static func at(index: Int, of count: Int) -> GuitarString {
        let fromTop = count - 1 - index
        let gauge = set[min(fromTop, set.count - 1)]
        return GuitarString(gauge: gauge, isWound: gauge >= 0.020)
    }

    /// Draws the string as metal: shadow, sheen, and winding ridges on wound strings.
    /// `rect` is the string's body; `vertical` is true for chord diagrams.
    func draw(in context: inout GraphicsContext, rect: CGRect, vertical: Bool) {
        let width = vertical ? rect.width : rect.height
        context.fill(Path(rect.offsetBy(dx: vertical ? width * 0.45 + 0.8 : 0, dy: vertical ? 0 : width * 0.45 + 0.8)),
                     with: .color(Color.black.opacity(0.22)))

        let colors = isWound ? GuitarString.nickel : GuitarString.steel
        context.fill(Path(rect), with: .linearGradient(
            Gradient(stops: [
                .init(color: colors[0], location: 0),
                .init(color: colors[1], location: 0.35),
                .init(color: colors[2], location: 0.6),
                .init(color: colors[0], location: 1),
            ]),
            startPoint: vertical ? CGPoint(x: rect.minX, y: 0) : CGPoint(x: 0, y: rect.minY),
            endPoint: vertical ? CGPoint(x: rect.maxX, y: 0) : CGPoint(x: 0, y: rect.maxY)))

        guard isWound else { return }
        context.drawLayer { wind in
            wind.clip(to: Path(rect))
            let pitch = max(1.6, width * 0.42)
            var ridges = Path()
            if vertical {
                var y = rect.minY
                while y < rect.maxY {
                    ridges.move(to: CGPoint(x: rect.minX, y: y))
                    ridges.addLine(to: CGPoint(x: rect.maxX, y: y + width * 0.45))
                    y += pitch
                }
            } else {
                var x = rect.minX
                while x < rect.maxX {
                    ridges.move(to: CGPoint(x: x, y: rect.maxY))
                    ridges.addLine(to: CGPoint(x: x + width * 0.45, y: rect.minY))
                    x += pitch
                }
            }
            wind.stroke(ridges, with: .color(Color.black.opacity(0.32)), lineWidth: max(0.5, pitch * 0.32))
        }
    }

    /// Edge, highlight, midtone.
    static let steel = [Color(hex: 0x6F757D), Color(hex: 0xF4F6F8), Color(hex: 0xB4BAC2)]
    static let nickel = [Color(hex: 0x5E574B), Color(hex: 0xEDE6D6), Color(hex: 0xA79E8C)]
}
