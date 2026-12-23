import SwiftUI
import GuitarKit

/// A classic vertical chord box: strings run top to bottom, the low string on the left.
struct ChordDiagramView: View {
    let voicing: Voicing
    let chord: Chord
    let tuning: Tuning
    var labelStyle: NoteLabelStyle = .fingers
    var leftHanded = false
    var visibleFrets = 5
    var palette: FretboardPalette = .maple

    /// First fret row shown. Open shapes start at the nut.
    private var startFret: Int {
        voicing.highestFret <= visibleFrets ? 1 : voicing.baseFret
    }

    var body: some View {
        GeometryReader { geo in
            let strings = tuning.stringCount
            let topSpace: CGFloat = 26
            let bottomSpace: CGFloat = 22
            // Room at the side for the fret badge ("12fr") clear of a dot on the outer string.
            let roughDot = min((geo.size.width - 60) / CGFloat(strings - 1),
                               (geo.size.height - topSpace - bottomSpace) / CGFloat(visibleFrets)) * 0.78
            // Only the badge's side is wide; the other side keeps the old margin, so the grid
            // (and its finger numbers) stays as big as before.
            let badgeSide: CGFloat = 32 + max(0, roughDot) / 2
            let otherSide: CGFloat = 26
            let labelWidth = leftHanded ? otherSide : badgeSide
            let gridWidth = geo.size.width - badgeSide - otherSide
            let gridHeight = geo.size.height - topSpace - bottomSpace
            let colSpacing = gridWidth / CGFloat(strings - 1)
            let rowSpacing = gridHeight / CGFloat(visibleFrets)
            let dot = min(colSpacing, rowSpacing) * 0.78

            let column: (Int) -> CGFloat = { s in
                let index = leftHanded ? strings - 1 - s : s
                return labelWidth + CGFloat(index) * colSpacing
            }
            let rowCenter: (Int) -> CGFloat = { fret in
                topSpace + (CGFloat(fret - startFret) + 0.5) * rowSpacing
            }

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    // Fret lines
                    for row in 0...visibleFrets {
                        let y = topSpace + CGFloat(row) * rowSpacing
                        var line = Path()
                        line.move(to: CGPoint(x: labelWidth, y: y))
                        line.addLine(to: CGPoint(x: labelWidth + gridWidth, y: y))
                        let isNut = row == 0 && startFret == 1
                        context.stroke(line, with: .color(isNut ? Theme.nut : Theme.fretWire), lineWidth: isNut ? 4 : 1.2)
                    }
                    // Strings
                    for s in 0..<strings {
                        let string = GuitarString.at(index: s, of: strings)
                        let width = max(1.1, CGFloat(string.gauge) * min(colSpacing / 30, 1.2) * 90)
                        let rect = CGRect(x: column(s) - width / 2, y: topSpace, width: width, height: gridHeight)
                        string.draw(in: &context, rect: rect, vertical: true)
                    }
                }

                // The starting fret, always shown (1fr too), so a shape's place is clear at a glance.
                if startFret >= 1 {
                    let room = max(24, badgeSide - dot / 2 - 3)
                    FretPositionBadge(fret: startFret, size: 10.5)
                        .fixedSize()
                        .frame(width: room, alignment: leftHanded ? .leading : .trailing)
                        .position(x: leftHanded ? geo.size.width - room / 2 : room / 2, y: rowCenter(startFret))
                }

                ForEach(voicing.barres) { barre in
                    let x1 = column(barre.fromString), x2 = column(barre.toString)
                    Capsule()
                        .fill((labelStyle == .fingers ? palette.fingers[max(0, min(3, barre.finger - 1))] : palette.barre).opacity(0.35))
                        .frame(width: abs(x2 - x1) + dot * 0.7, height: dot * 0.7)
                        .position(x: (x1 + x2) / 2, y: rowCenter(barre.fret))
                }

                ForEach(0..<strings, id: \.self) { s in
                    let x = column(s)
                    // Above the nut: open or muted
                    Group {
                        if let fret = voicing.frets[s] {
                            if fret == 0 {
                                Circle().strokeBorder(palette.degreeColor(chord.interval(of: tuning.pitchClass(string: s, fret: 0))?.degree ?? 1), lineWidth: 1.8)
                                    .frame(width: dot * 0.55, height: dot * 0.55)
                            }
                        } else {
                            Image(systemName: "xmark")
                                .font(.system(size: dot * 0.38, weight: .heavy))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    .position(x: x, y: topSpace - 13)

                    if let fret = voicing.frets[s], fret > 0 {
                        NoteDot(marker: marker(string: s, fret: fret), diameter: dot, palette: palette, labelScale: 0.55)
                            .position(x: x, y: rowCenter(fret))
                    }

                    Text(tuning.stringNames[s])
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .position(x: x, y: topSpace + gridHeight + 12)
                }
            }
        }
    }

    private func marker(string: Int, fret: Int) -> FretMarker {
        let pitch = tuning.pitchClass(string: string, fret: fret)
        return FretMarker(string: string, fret: fret,
                          label: ChordMarkers.label(string: string, fret: fret, voicing: voicing, chord: chord, tuning: tuning, style: labelStyle),
                          degree: chord.interval(of: pitch)?.degree ?? 1,
                          finger: labelStyle == .fingers ? voicing.fingers[string] : nil)
    }
}

/// Turns a voicing into fretboard markers.
enum ChordMarkers {
    static func label(string: Int, fret: Int, voicing: Voicing, chord: Chord, tuning: Tuning, style: NoteLabelStyle) -> String {
        let pitch = tuning.pitchClass(string: string, fret: fret)
        switch style {
        case .fingers:
            if fret == 0 { return "" }
            return voicing.fingers[string].map(String.init) ?? ""
        case .intervals:
            return chord.interval(of: pitch)?.description ?? ""
        case .notes:
            return chord.spelledNote(for: pitch).pretty
        }
    }

    static func markers(for voicing: Voicing, chord: Chord, tuning: Tuning, style: NoteLabelStyle) -> [FretMarker] {
        voicing.frets.enumerated().compactMap { string, fret in
            guard let fret else { return nil }
            let pitch = tuning.pitchClass(string: string, fret: fret)
            return FretMarker(string: string, fret: fret,
                              label: label(string: string, fret: fret, voicing: voicing, chord: chord, tuning: tuning, style: style),
                              degree: chord.interval(of: pitch)?.degree ?? 1,
                              finger: style == .fingers && fret > 0 ? voicing.fingers[string] : nil,
                              isOpen: fret == 0)
        }
    }
}

/// The fret a shape starts at ("5fr"), in bright yellow so where to play stands out.
struct FretPositionBadge: View {
    let fret: Int
    var size: CGFloat = 11

    var body: some View {
        Text("\(fret)fr")
            .font(.system(size: size, weight: .heavy).monospacedDigit())
            .foregroundStyle(Color(hex: 0x1A1400))
            .padding(.horizontal, size * 0.4)
            .padding(.vertical, size * 0.12)
            .background(Capsule().fill(Color(hex: 0xFFD60A)))
            .fixedSize()
            .help("This shape starts at fret \(fret)")
    }
}
