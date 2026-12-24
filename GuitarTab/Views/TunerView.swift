import SwiftUI
import AppKit
import GuitarKit

/// Tuner and input check: shows the note being played, how far off it is, the nearest
/// string of the current tuning, and the notes and chord the app hears.
struct TunerView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tuner")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Check your input, tune up, and see what the app hears.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
            }
            .padding(.top, 8)

            switch audio.status {
            case .denied:
                MicrophoneDeniedPanel()
            case let .failed(message):
                MessagePanel(symbol: "exclamationmark.triangle", title: "Input unavailable", detail: message)
            default:
                HStack(alignment: .top, spacing: 18) {
                    TunerDial()
                        .frame(maxWidth: .infinity)
                        .frame(height: 330)
                        .glassPanel(cornerRadius: 22)
                    HearingPanel()
                        .frame(width: 380)
                        .frame(height: 330)
                        .glassPanel(cornerRadius: 22)
                }
                StringStrip()
                    .glassPanel(cornerRadius: 22)
                DiagnosticBar()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .onAppear { audio.acquire() }
        .onDisappear { audio.release() }
    }
}

// MARK: - Dial

private struct TunerDial: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio

    var body: some View {
        let heard = audio.heard
        let inTune = heard.note != nil && abs(heard.cents) < 3
        VStack(spacing: 14) {
            if let note = heard.note {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(PitchClass(note).name(settings.accidentalStyle).replacingOccurrences(of: "#", with: "♯").replacingOccurrences(of: "b", with: "♭"))
                        .font(.system(size: 96, weight: .bold, design: .rounded))
                    Text("\(note / 12 - 1)")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                .foregroundStyle(inTune ? Theme.fifth : Theme.textPrimary)
                .contentTransition(.numericText())
            } else {
                Text("—")
                    .font(.system(size: 96, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textTertiary)
            }

            CentsMeter(cents: heard.note == nil ? nil : heard.cents)
                .frame(height: 64)
                .padding(.horizontal, 36)

            HStack(spacing: 22) {
                Label(heard.note == nil ? "Play a single string" : String(format: "%+.1f cents", heard.cents),
                      systemImage: inTune ? "checkmark.circle.fill" : "dial.medium")
                    .foregroundStyle(inTune ? Theme.fifth : Theme.textSecondary)
                if heard.note != nil {
                    Text(String(format: "%.2f Hz", heard.frequency))
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
                Text("A4 = \(Int(settings.a4Reference)) Hz")
                    .foregroundStyle(Theme.textTertiary)
            }
            .font(.system(size: 13, weight: .medium))
        }
        .padding(20)
        .animation(.easeOut(duration: 0.08), value: heard.cents)
    }
}

/// −50…+50 cent scale with a needle; the centre band is "in tune" (±3 cents).
private struct CentsMeter: View {
    let cents: Double?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let x = { (c: Double) -> CGFloat in w / 2 + CGFloat(max(-50, min(50, c)) / 50) * (w / 2) }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Theme.fifth.opacity(0.18))
                    .frame(width: x(3) - x(-3), height: h * 0.62)
                    .position(x: w / 2, y: h * 0.31)
                ForEach(Array(stride(from: -50, through: 50, by: 5)), id: \.self) { c in
                    let major = c % 25 == 0
                    Rectangle()
                        .fill(c == 0 ? Theme.fifth : Theme.textTertiary.opacity(major ? 0.9 : 0.45))
                        .frame(width: c == 0 ? 2 : 1, height: major ? h * 0.5 : h * 0.28)
                        .position(x: x(Double(c)), y: h * 0.31)
                    if major {
                        Text(c == 0 ? "0" : String(format: "%+d", c))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.textTertiary)
                            .position(x: x(Double(c)), y: h * 0.86)
                    }
                }
                if let cents {
                    Capsule()
                        .fill(abs(cents) < 3 ? Theme.fifth : Theme.accent)
                        .frame(width: 5, height: h * 0.7)
                        .shadow(color: (abs(cents) < 3 ? Theme.fifth : Theme.accent).opacity(0.5), radius: 6)
                        .position(x: x(cents), y: h * 0.31)
                }
            }
        }
    }
}

// MARK: - Hearing

/// The notes found in the latest chord frame and the chord name they suggest.
private struct HearingPanel: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio

    var body: some View {
        let frame = audio.heard.chord
        VStack(alignment: .leading, spacing: 14) {
            Text("HEARING")
                .font(.system(size: 10.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Theme.textSecondary)
            Text(audio.heard.chordName ?? (frame.notes.isEmpty ? "Silence" : "—"))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(audio.heard.chordName == nil ? Theme.textTertiary : Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text("Strum a chord to test chord recognition. Single notes show in the tuner.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            FlowNotes(notes: frame.notes, style: settings.accidentalStyle)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text("Level").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary)
                LevelMeter(db: audio.level, gate: settings.noiseGateDB)
                    .frame(height: 8)
                Text(audio.level > -119 ? String(format: "%.0f dB", audio.level) : "—")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: 56, alignment: .trailing)
            }
        }
        .padding(20)
    }
}

private struct FlowNotes: View {
    let notes: [DetectedNote]
    let style: AccidentalStyle

    var body: some View {
        let columns = [GridItem(.adaptive(minimum: 58), spacing: 6)]
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(notes, id: \.midi) { note in
                Text(PitchClass(note.midi).name(style) + "\(note.midi / 12 - 1)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.onAccent)
                    .frame(minWidth: 52, minHeight: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.accent.opacity(0.35 + 0.65 * Double(note.strength))))
            }
        }
    }
}

// MARK: - Strings

/// The open strings of the current tuning; the one being tuned lights up with a hint.
private struct StringStrip: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio

    var body: some View {
        let tuning = settings.tuning
        let heard = audio.heard
        let played = heard.note.map { Double($0) + heard.cents / 100 }
        let nearest: Int? = played.flatMap { p in
            let best = tuning.openNotes.indices.min { abs(Double(tuning.openNotes[$0]) - p) < abs(Double(tuning.openNotes[$1]) - p) }
            return best.flatMap { abs(Double(tuning.openNotes[$0]) - p) < 2.5 ? $0 : nil }
        }
        HStack(spacing: 10) {
            Text("\(tuning.name.uppercased())")
                .font(.system(size: 10.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 150, alignment: .leading)
            ForEach(Array(tuning.openNotes.enumerated()), id: \.offset) { index, midi in
                let active = nearest == index
                let offset = played.map { ($0 - Double(midi)) * 100 } ?? 0
                VStack(spacing: 3) {
                    Text(PitchClass(midi).name(settings.accidentalStyle) + "\(midi / 12 - 1)")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text(active ? hint(offset) : "String \(tuning.stringCount - index)")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(active ? Theme.onAccent : Theme.controlText)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(active ? (abs(offset) < 3 ? Theme.fifth : Theme.accent) : Theme.control))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.panelStroke, lineWidth: active ? 0 : 1))
            }
        }
        .padding(16)
        .animation(.easeOut(duration: 0.12), value: nearest)
    }

    private func hint(_ cents: Double) -> String {
        if abs(cents) < 3 { return "In tune" }
        return cents < 0 ? String(format: "Tune up %.0f¢", -cents) : String(format: "Tune down %.0f¢", cents)
    }
}

// MARK: - Shared pieces

/// Horizontal meter from −60 to 0 dBFS with a mark at the noise gate.
struct LevelMeter: View {
    let db: Float
    var gate: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let fraction = CGFloat(max(0, min(1, (db + 60) / 60)))
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.control).overlay(Capsule().strokeBorder(Theme.panelStroke))
                Capsule()
                    .fill(LinearGradient(colors: [Theme.fifth, Theme.fifth, Theme.second, Theme.third],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: w)
                    .mask(alignment: .leading) { Rectangle().frame(width: w * fraction) }
                if let gate {
                    Rectangle()
                        .fill(Theme.textSecondary)
                        .frame(width: 2)
                        .offset(x: w * CGFloat(max(0, min(1, (gate + 60) / 60))) - 1)
                        .help("Noise gate: input below this is ignored")
                }
            }
        }
        .animation(.linear(duration: 0.05), value: db)
    }
}

/// Which input is in use, with its level; opens Settings.
struct InputBadge: View {
    @Environment(AudioMonitor.self) private var audio

    var body: some View {
        SettingsLink {
            HStack(spacing: 10) {
                Image(systemName: audio.activeDevice?.isBuiltIn == false ? "cable.connector" : "mic")
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(audio.activeDevice?.name ?? "No input")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    if let device = audio.activeDevice, device.channelCount > 1 {
                        Text(device.channelNames[audio.channel])
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                LevelMeter(db: audio.level).frame(width: 90, height: 7)
                Image(systemName: "gearshape").foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glassPanel(cornerRadius: 14)
        }
        .buttonStyle(.plain)
        .help("Choose the input in Settings → Audio")
    }
}

struct MicrophoneDeniedPanel: View {
    @Environment(AudioMonitor.self) private var audio

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "mic.slash").font(.system(size: 40, weight: .light)).foregroundStyle(Theme.accent)
            Text("Microphone access is off").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.textPrimary)
            Text("GuitarTab needs input access to hear your guitar, from the built-in mic, an audio interface or a USB guitar cable. Turn on GuitarTab under Privacy & Security → Microphone, then come back.")
                .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).frame(maxWidth: 460)
            Button("Open Privacy Settings") { audio.openPrivacySettings() }
                .buttonStyle(.borderedProminent)
        }
        .padding(36)
        .frame(maxWidth: .infinity)
        .glassPanel(cornerRadius: 22)
    }
}

struct MessagePanel: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 36, weight: .light)).foregroundStyle(Theme.accent)
            Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.textPrimary)
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).frame(maxWidth: 460)
        }
        .padding(36)
        .frame(maxWidth: .infinity)
        .glassPanel(cornerRadius: 22)
    }
}

/// Records 15 seconds of the raw input and the detector readings to Downloads, for fixing
/// recognition with a real guitar and interface.
private struct DiagnosticBar: View {
    @Environment(AudioMonitor.self) private var audio

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.badge.magnifyingglass")
                .foregroundStyle(Theme.accent)
            if audio.recordingProgress != nil {
                Circle().fill(.red).frame(width: 9, height: 9)
                Text("Recording \(Int(audio.recordingElapsed) / 60):\(String(format: "%02d", Int(audio.recordingElapsed) % 60)). Play, then press Stop. (Stops by itself after 10 minutes.)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                Spacer()
                Button("Stop") { audio.stopRecording() }
                    .keyboardShortcut(.defaultAction)
            } else {
                switch audio.lastRecording {
                case let .success(url):
                    Text("Saved to Downloads: \(url.lastPathComponent)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                case let .failure(error):
                    Text("Couldn't save the recording: \(error.localizedDescription)")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                    Spacer()
                case nil:
                    Text("Notes not reading right? Record a test so the detector can be tuned to your guitar.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                }
                Button("Record test") { audio.recordDiagnostic() }
                    .disabled(audio.status != .running)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassPanel(cornerRadius: 16)
    }
}
