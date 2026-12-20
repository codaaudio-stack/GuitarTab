import SwiftUI
import GuitarKit

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Favorites.self) private var favorites
    @State private var confirmClear = false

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
                Section("Favorites") {
                    LabeledContent("Favorite chords", value: "\(favorites.items.count)")
                    Button("Clear all favorites…", role: .destructive) { confirmClear = true }
                        .disabled(favorites.items.isEmpty)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "guitars") }
            .alert("Clear all \(favorites.items.count) favorite chords?", isPresented: $confirmClear) {
                Button("Clear all", role: .destructive) { favorites.removeAll() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes every chord from Favorite chords. It can't be undone.")
            }

            AudioSettingsTab()
                .tabItem { Label("Audio", systemImage: "waveform") }
        }
        .frame(width: 560, height: 640)
    }
}

/// Input device, channel, levels, noise gate and tuning reference.
private struct AudioSettingsTab: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Input", selection: Binding(get: { settings.inputDeviceUID }, set: { audio.select(deviceUID: $0) })) {
                    Text("System default input").tag("")
                    ForEach(audio.devices) { device in
                        Text(device.name).tag(device.uid)
                    }
                    // Keep a remembered device selectable while it's unplugged.
                    if !settings.inputDeviceUID.isEmpty && !audio.devices.contains(where: { $0.uid == settings.inputDeviceUID }) {
                        Text("Disconnected device").tag(settings.inputDeviceUID)
                    }
                }
                if audio.usingFallback, let device = audio.activeDevice {
                    Label("Your chosen input isn't connected. Using \(device.name) until it's back.", systemImage: "cable.connector.slash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                if let device = audio.activeDevice {
                    LabeledContent("Type", value: device.kind)
                    if device.channelCount > 1 {
                        Picker("Guitar is on", selection: Binding(get: { audio.channel }, set: { audio.select(channel: $0) })) {
                            ForEach(0..<device.channelCount, id: \.self) { i in
                                Text(device.channelNames[i]).tag(i)
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(0..<min(device.channelCount, audio.channelLevels.count), id: \.self) { i in
                                HStack(spacing: 10) {
                                    Text(device.channelNames[i])
                                        .font(.system(size: 11, weight: i == audio.channel ? .semibold : .regular))
                                        .frame(width: 130, alignment: .leading)
                                        .lineLimit(1)
                                    LevelMeter(db: audio.channelLevels[i]).frame(height: 6)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        HStack {
                            Button(audio.findingGuitar ? "Listening… play your guitar" : "Find my guitar") { audio.findGuitar() }
                                .disabled(audio.findingGuitar || audio.status != .running)
                            Text("Strum for a few seconds and the loudest input is chosen.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        LabeledContent("Level") { LevelMeter(db: audio.level).frame(width: 220, height: 7) }
                    }
                    if let format = audio.format {
                        LabeledContent("Latency", value: String(format: "%d-sample buffer at %.1f kHz · about %.1f ms in",
                                                                format.bufferFrames, format.sampleRate / 1000, format.inputMilliseconds))
                    }
                }
                if audio.status == .denied {
                    HStack {
                        Text("Microphone access is off for GuitarTab.")
                        Spacer()
                        Button("Open Privacy Settings") { audio.openPrivacySettings() }
                    }
                } else if case let .failed(message) = audio.status {
                    Text(message).foregroundStyle(.red)
                }
            } header: {
                Text("Input")
            } footer: {
                Text("Plug an electric guitar into an interface's Hi-Z input (for example on a UA Apollo), use a USB guitar cable, or play an acoustic near the built-in microphone.")
                    .foregroundStyle(.secondary)
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Noise gate")
                        Spacer()
                        Text("\(Int(settings.noiseGateDB)) dB").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.noiseGateDB, in: -80...(-25), step: 1)
                    LevelMeter(db: audio.level, gate: settings.noiseGateDB).frame(height: 7)
                }
                Stepper("Tuning reference: A4 = \(Int(settings.a4Reference)) Hz", value: $settings.a4Reference, in: 430...450, step: 1)
            } header: {
                Text("Listening")
            } footer: {
                Text("Set the gate just above the meter's level when you aren't playing, so hum and room noise aren't heard as notes.")
                    .foregroundStyle(.secondary)
            }

            Section("Playback") {
                Toggle("Play chords and scales as sound", isOn: $settings.playbackEnabled)
            }
        }
        .formStyle(.grouped)
        .onAppear { audio.acquire() }
        .onDisappear { audio.release() }
    }
}
