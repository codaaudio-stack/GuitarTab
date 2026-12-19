import SwiftUI
import GuitarKit

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        TabView {
            Form {
                Section("Guitar") {
                    Picker("Tuning", selection: $settings.tuningID) {
                        ForEach(Tuning.presets) { tuning in
                            Text("\(tuning.name)  ·  \(tuning.notation)").tag(tuning.id)
                        }
                    }
                    Toggle("Left-handed", isOn: $settings.leftHanded)
                    Stepper("Frets shown: \(settings.fretCount)", value: $settings.fretCount, in: 12...24)
                }
                Section("Display") {
                    Picker("Appearance", selection: $settings.appearance) {
                        ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Fretboard", selection: $settings.fretboardShade) {
                        ForEach(FretboardShade.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Note names", selection: $settings.accidentalStyle) {
                        Text("Sharps (C♯)").tag(AccidentalStyle.sharps)
                        Text("Flats (D♭)").tag(AccidentalStyle.flats)
                    }
                    Picker("Dot labels", selection: $settings.labelStyle) {
                        ForEach(NoteLabelStyle.allCases) { Text($0.title).tag($0) }
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "guitars") }

            Form {
                Section {
                    Toggle("Play chords and scales as sound", isOn: $settings.playbackEnabled)
                } footer: {
                    Text("Playback and microphone input arrive with the listening features in phase 2.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Audio", systemImage: "waveform") }
        }
        .frame(width: 500, height: 380)
    }
}
