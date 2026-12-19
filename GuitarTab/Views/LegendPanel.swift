import SwiftUI
import GuitarKit

/// A small key that explains the dots, and changes with the label style
/// (Fingers, Intervals or Notes) and with the chord and voicing on screen.
struct LegendPanel: View {
    let chord: Chord
    let voicing: Voicing?
    let tuning: Tuning
    let style: NoteLabelStyle

    /// The key never grows past this height; more content adds a column instead.
    static let maxHeight: CGFloat = 214

    @AppStorage("legendExpanded") private var expanded = true
    @Environment(AppSettings.self) private var settings

    /// Pitch classes that sound in the current voicing.
    private var sounding: Set<PitchClass> {
        guard let voicing else { return [] }
        return Set(voicing.midiNotes(in: tuning).map(PitchClass.init))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                    Text("KEY · \(style.title.uppercased())")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.8)
                        .contentTransition(.opacity)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                }
                .foregroundStyle(Theme.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                HStack(alignment: .top, spacing: 14) {
                    column { toneList }
                        .frame(width: 190)
                    Divider().overlay(Theme.panelStroke)
                    column {
                        dotKey
                        if let voicing { voicingSummary(voicing) }
                    }
                    .frame(width: 200)
                    if style == .fingers {
                        Divider().overlay(Theme.panelStroke)
                        column { fingerKey }
                            .frame(width: 96)
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
                .frame(maxHeight: Self.maxHeight - 44, alignment: .top)
                .transition(.opacity)
            }
        }
        .padding(12)
        .fixedSize(horizontal: true, vertical: false)
        .glassPanel(cornerRadius: 14)
        .animation(.easeInOut(duration: 0.2), value: style)
        .animation(.easeInOut(duration: 0.2), value: chord.id)
    }

    /// One column of the key. Scrolls only if a very large chord overflows it.
    private func column<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let body = VStack(alignment: .leading, spacing: 10) { content() }
        return ViewThatFits(in: .vertical) {
            body
            ScrollView(.vertical, showsIndicators: false) { body }
        }
    }

    // MARK: Sections

    private var dotKey: some View {
        let columns = [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 7) {
            if style == .fingers {
                KeyRow(symbol: AnyView(Circle().fill(Theme.control).overlay(Circle().strokeBorder(settings.fretboardShade.palette.rootRing, lineWidth: 2)).frame(width: 14, height: 14)),
                       text: "Ring = root (\(chord.root.pretty))")
            } else {
                KeyRow(symbol: AnyView(SwatchDot(degree: 1, palette: settings.fretboardShade.palette)), text: "Root (\(chord.root.pretty))")
            }
            KeyRow(symbol: AnyView(SwatchDot(degree: 1, isOpen: true, palette: settings.fretboardShade.palette)), text: "Open string")
            KeyRow(symbol: AnyView(Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.muted)),
                   text: "Don't play")
            if style == .fingers {
                KeyRow(symbol: AnyView(Capsule().fill(settings.fretboardShade.palette.barre.opacity(0.6)).frame(width: 7, height: 16)),
                       text: "Barre")
            }
        }
    }

    private var fingerKey: some View {
        let fingers = [("1", "Index"), ("2", "Middle"), ("3", "Ring"), ("4", "Pinky")]
        return VStack(alignment: .leading, spacing: 7) {
            Text("Fingers")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
            ForEach(fingers, id: \.0) { number, name in
                KeyRow(symbol: AnyView(FingerBadge(text: number, palette: settings.fretboardShade.palette)), text: name)
            }
        }
    }

    /// Chord tones, plus a slash bass that isn't one of them.
    private var toneRows: [(Interval, SpelledNote)] {
        var rows = Array(zip(chord.type.intervals, chord.notes))
        if let bass = chord.bass, let interval = chord.bassInterval,
           !rows.contains(where: { $0.1.pitchClass == bass.pitchClass }) {
            rows.append((interval, bass))
        }
        return rows
    }

    private var toneCaption: String {
        switch style {
        case .fingers: return "The notes in this chord"
        case .intervals: return "Numbers are steps from the root"
        case .notes: return "Letters are the note names"
        }
    }

    /// One row per chord tone: interval, name and note, dimmed when this voicing leaves it out.
    private var toneList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(toneCaption)
                .lineLimit(1)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
            ForEach(Array(toneRows.enumerated()), id: \.offset) { _, row in
                let interval = row.0
                let note = row.1
                let present = sounding.isEmpty || sounding.contains(note.pitchClass)
                HStack(spacing: 8) {
                    NumberBadge(text: style == .notes ? note.pretty : interval.description,
                                degree: interval.degree, neutral: style == .fingers,
                                palette: settings.fretboardShade.palette)
                    Text(chord.bass == note && chord.rootPosition.interval(of: note.pitchClass) == nil
                         ? "Bass · " + interval.fullName : interval.fullName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 4)
                    Text(style == .notes ? interval.description : note.pretty)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                .opacity(present ? 1 : 0.38)
                .help(present ? "" : "Left out of this voicing")
            }
            if chord.notes.contains(where: { !sounding.isEmpty && !sounding.contains($0.pitchClass) }) {
                Text("Faded steps are left out of this voicing")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    /// The shape as a tiny tab: each string's name above the fret to press (x = don't play, 0 = open).
    private func voicingSummary(_ voicing: Voicing) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Frets, low → high string")
                Spacer()
                Text(voicing.baseFret == 0 ? "Open" : "Fret \(voicing.baseFret)")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.textSecondary)

            HStack(spacing: 4) {
                ForEach(Array(voicing.frets.enumerated()), id: \.offset) { string, fret in
                    VStack(spacing: 2) {
                        Text(tuning.stringNames[string])
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Theme.textTertiary)
                        Text(fret.map(String.init) ?? "x")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(fret == nil ? Theme.muted : Theme.textPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.panelStroke))
                }
            }
            .help("x = don't play that string, 0 = play it open, any other number = the fret to press")
        }
    }
}

private struct KeyRow: View {
    let symbol: AnyView
    let text: String
    var body: some View {
        HStack(spacing: 7) {
            symbol.frame(width: 18, height: 18)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

private struct SwatchDot: View {
    let degree: Int
    var isOpen = false
    var palette: FretboardPalette = .maple
    var body: some View {
        NoteDot(marker: FretMarker(string: 0, fret: 0, label: "", degree: degree, isOpen: isOpen), diameter: 14, palette: palette)
    }
}

private struct NumberBadge: View {
    let text: String
    var degree = 1
    var neutral = false
    var palette: FretboardPalette = .maple
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(neutral ? Theme.textPrimary : palette.degreeText(degree))
            .frame(minWidth: 20, minHeight: 20)
            .padding(.horizontal, text.count > 2 ? 3 : 0)
            .background(Capsule().fill(neutral ? Theme.control : palette.degreeColor(degree)))
            .overlay(Capsule().strokeBorder(neutral ? Theme.panelStroke : .clear))
    }
}

private struct FingerBadge: View {
    let text: String
    let palette: FretboardPalette
    var body: some View {
        let index = max(0, min(3, (Int(text) ?? 1) - 1))
        Text(text)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(palette.fingerText[index])
            .frame(width: 20, height: 20)
            .background(Circle().fill(palette.fingers[index]))
    }
}
