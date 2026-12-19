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

    /// First fret row shown. Open shapes start at the nut.
    private var startFret: Int {
        voicing.highestFret <= visibleFrets ? 1 : voicing.baseFret
    }

    var body: some View {
        GeometryReader { geo in
            let strings = tuning.stringCount
            let labelWidth: CGFloat = 26
            let topSpace: CGFloat = 26
            let bottomSpace: CGFloat = 22
            let gridWidth = geo.size.width - labelWidth * 2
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
                        context.stroke(line, with: .color(isNut ? Theme.nut : Theme.fretWire.opacity(0.4)), lineWidth: isNut ? 5 : 1.2)
                    }
                    // Strings
                    for s in 0..<strings {
                        var line = Path()
                        let x = column(s)
                        line.move(to: CGPoint(x: x, y: topSpace))
                        line.addLine(to: CGPoint(x: x, y: topSpace + gridHeight))
                        context.stroke(line, with: .color(Theme.string.opacity(0.55)), lineWidth: 0.8 + CGFloat(strings - 1 - s) * 0.22)
                    }
                }

                if startFret > 1 {
                    Text("\(startFret)fr")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .position(x: leftHanded ? labelWidth + gridWidth + 14 : 12, y: rowCenter(startFret))
                }

                ForEach(voicing.barres) { barre in
                    let x1 = column(barre.fromString), x2 = column(barre.toString)
                    Capsule()
                        .fill(Theme.accentGradient.opacity(0.5))
                        .frame(width: abs(x2 - x1) + dot * 0.7, height: dot * 0.7)
                        .position(x: (x1 + x2) / 2, y: rowCenter(barre.fret))
                }

                ForEach(0..<strings, id: \.self) { s in
                    let x = column(s)
                    // Above the nut: open or muted
                    Group {
                        if let fret = voicing.frets[s] {
                            if fret == 0 {
                                Circle().strokeBorder(Theme.amber, lineWidth: 1.8)
                                    .frame(width: dot * 0.55, height: dot * 0.55)
                            }
                        } else {
                            Image(systemName: "xmark")
                                .font(.system(size: dot * 0.38, weight: .heavy))
                                .foregroundStyle(Theme.coral.opacity(0.9))
                        }
                    }
                    .position(x: x, y: topSpace - 13)

                    if let fret = voicing.frets[s], fret > 0 {
                        NoteDot(marker: marker(string: s, fret: fret), diameter: dot)
                            .position(x: x, y: rowCenter(fret))
                    }

                    Text(tuning.stringNames[s])
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textTertiary)
                        .position(x: x, y: topSpace + gridHeight + 12)
                }
            }
        }
    }

    private func marker(string: Int, fret: Int) -> FretMarker {
        let pitch = tuning.pitchClass(string: string, fret: fret)
        let isRoot = pitch == chord.root.pitchClass
        return FretMarker(string: string, fret: fret,
                          label: ChordMarkers.label(string: string, fret: fret, voicing: voicing, chord: chord, tuning: tuning, style: labelStyle),
                          role: isRoot ? .root : .chordTone)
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
            return chord.notes.first { $0.pitchClass == pitch }?.pretty ?? pitch.name()
        }
    }

    static func markers(for voicing: Voicing, chord: Chord, tuning: Tuning, style: NoteLabelStyle) -> [FretMarker] {
        voicing.frets.enumerated().compactMap { string, fret in
            guard let fret else { return nil }
            let pitch = tuning.pitchClass(string: string, fret: fret)
            let role: FretMarker.Role = fret == 0 ? .open : (pitch == chord.root.pitchClass ? .root : .chordTone)
            return FretMarker(string: string, fret: fret,
                              label: label(string: string, fret: fret, voicing: voicing, chord: chord, tuning: tuning, style: style),
                              role: role)
        }
    }
}
