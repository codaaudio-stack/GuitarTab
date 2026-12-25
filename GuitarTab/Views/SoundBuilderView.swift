import SwiftUI
import UniformTypeIdentifiers
import GuitarKit

/// The Sound Builder: presets on the left, the listen-back output at the top, the signal chain,
/// and the controls of the selected block. Detection always hears the clean DI; this is only
/// what the player hears.
struct SoundBuilderView: View {
    @Environment(ToneLibrary.self) private var library

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            PresetSidebar()
                .frame(width: 250)
            ScrollView {
                VStack(spacing: 16) {
                    PresetHeader()
                    MonitorBar()
                    ChainStrip()
                    HStack(alignment: .top, spacing: 16) {
                        BlockEditor(kind: library.selectedBlock)
                            .frame(maxWidth: .infinity)
                        VStack(spacing: 16) {
                            QuickEffectPanel(kind: .delay)
                            QuickEffectPanel(kind: .reverb)
                        }
                        .frame(width: 330)
                    }
                }
                .padding(.bottom, 20)
            }
            .scrollIndicators(.automatic)
        }
        .padding(20)
    }
}

// MARK: Presets

private struct PresetSidebar: View {
    @Environment(ToneLibrary.self) private var library
    @State private var renaming: TonePreset?
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("Factory sounds")
            ForEach(library.factory) { row($0) }
            sectionTitle("My presets").padding(.top, 12)
            if library.userPresets.isEmpty {
                Text("Change any sound and choose Save as new preset to keep it here.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 10)
            }
            ScrollView {
                VStack(spacing: 6) { ForEach(library.userPresets) { row($0) } }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .glassPanel()
        .alert("Rename preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let p = renaming { library.rename(p.id, to: newName) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s.uppercased())
            .font(.system(size: 10.5, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 10)
    }

    private func row(_ preset: TonePreset) -> some View {
        let selected = preset.id == library.selectedID
        return Button { library.select(preset.id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(preset.name).font(.system(size: 13, weight: .semibold))
                    if selected && library.isModified {
                        Text("Edited").font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Theme.accent.opacity(selected ? 0.25 : 0.12)))
                    }
                }
                Text(preset.summary.isEmpty ? preset.chainSummary : preset.summary)
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                    .opacity(0.75)
            }
            .foregroundStyle(selected ? Theme.onAccent : Theme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Theme.accent : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !preset.isFactory {
                Button("Rename…") { newName = preset.name; renaming = preset }
                Button("Delete", role: .destructive) { library.delete(preset.id) }
            }
        }
    }
}

private struct PresetHeader: View {
    @Environment(ToneLibrary.self) private var library
    @State private var saving = false
    @State private var name = ""

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(library.current.name)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Text(library.current.detail.isEmpty ? library.current.chainSummary : library.current.detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            Spacer()
            Button("Revert") { library.revert() }
                .disabled(!library.isModified)
            if !library.current.isFactory {
                Button("Save") { library.saveChanges() }
                    .disabled(!library.isModified)
            }
            Button("Save as new preset…") {
                name = library.current.isFactory ? "My \(library.current.name)" : library.current.name + " 2"
                saving = true
            }
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .alert("Save as new preset", isPresented: $saving) {
            TextField("Name", text: $name)
            Button("Save") { library.saveAsNew(name: name) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your preset keeps every block, model and knob setting, plus the tempo.")
        }
    }
}

// MARK: Output

/// Where listen-back goes: device, channels, on/off and the measured delay.
private struct MonitorBar: View {
    @Environment(AudioMonitor.self) private var audio

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Toggle(isOn: Binding(get: { audio.monitoringOn }, set: { audio.setMonitoring($0) })) {
                    Label("Listen back", systemImage: "headphones")
                        .font(.system(size: 13, weight: .semibold))
                }
                .toggleStyle(.switch)

                Divider().frame(height: 22)

                Picker("Output", selection: Binding(
                    get: { audio.preferredOutput()?.uid ?? "" },
                    set: { audio.selectOutput(uid: $0) })) {
                    ForEach(audio.outputDevices) { d in Text(d.name).tag(d.uid) }
                }
                .frame(maxWidth: 280)

                if let device = audio.activeOutput ?? audio.preferredOutput(), device.channelCount > 1 {
                    let route = audio.outputRoute
                    Picker("Channels", selection: Binding(
                        get: { route.first * 2 + (route.stereo ? 0 : 1) },
                        set: { audio.selectOutputRoute(first: $0 / 2, stereo: $0 % 2 == 0) })) {
                        ForEach(Array(device.routes.enumerated()), id: \.offset) { _, r in
                            Text(r.label).tag(r.first * 2 + (r.stereo ? 0 : 1))
                        }
                    }
                    .frame(maxWidth: 260)
                }

                Spacer()

                if audio.monitoringOn {
                    InputMeter(level: audio.level)
                    if let ms = audio.monitorLatencyMs {
                        Text(String(format: "%.1f ms", ms))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(ms < 12 ? Theme.fifth : Theme.second)
                            .help("Time from string to speaker. Under about 10 ms feels like a real amp.")
                    }
                }
            }
            if let message = audio.monitorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.second)
            } else if case let .failed(reason) = audio.status, audio.monitoringOn {
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.second)
            } else if !audio.monitoringOn {
                Text("Detection always uses your clean guitar. Listen back only changes what you hear.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(14)
        .glassPanel(cornerRadius: 16)
    }
}

private struct InputMeter: View {
    let level: Float

    var body: some View {
        let fill = CGFloat(min(max((level + 60) / 60, 0), 1))
        HStack(spacing: 6) {
            Image(systemName: "guitars").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.panelStroke)
                Capsule().fill(level > -3 ? Theme.third : level > -12 ? Theme.second : Theme.fifth)
                    .frame(width: 90 * fill)
            }
            .frame(width: 90, height: 6)
        }
        .help("Input level")
    }
}

// MARK: Chain

private struct ChainStrip: View {
    @Environment(ToneLibrary.self) private var library

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(ToneBlockKind.allCases.enumerated()), id: \.element) { i, kind in
                if i > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 16)
                }
                ChainBlock(kind: kind)
            }
        }
        .padding(12)
        .glassPanel(cornerRadius: 16)
    }
}

private struct ChainBlock: View {
    @Environment(ToneLibrary.self) private var library
    let kind: ToneBlockKind
    @State private var hovering = false

    var body: some View {
        let block = library.current[kind]
        let selected = library.selectedBlock == kind
        let model = ToneCatalog.model(kind, id: block.modelID)
        let on = block.enabled || !kind.canBypass
        Button { withAnimation(.easeOut(duration: 0.15)) { library.selectedBlock = kind } } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(on ? Theme.fifth : Theme.textTertiary.opacity(0.4))
                        .frame(width: 7, height: 7)
                        .shadow(color: on ? Theme.fifth.opacity(0.8) : .clear, radius: 3)
                    Text(kind.title.uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(selected ? Theme.onAccent.opacity(0.85) : Theme.textTertiary)
                }
                Text(model.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(selected ? Theme.onAccent : (on ? Theme.textPrimary : Theme.textTertiary))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
                if selected {
                    shape.fill(Theme.accent)
                } else {
                    shape.fill(hovering ? Theme.controlHover : Theme.control)
                        .overlay(shape.strokeBorder(Theme.panelStroke))
                }
            }
            .opacity(on || selected ? 1 : 0.7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            if kind.canBypass {
                Button(block.enabled ? "Turn off" : "Turn on") { library.setEnabled(kind, !block.enabled) }
            }
        }
    }
}

// MARK: Block editor

/// Models to choose from, a note on the selected one, and its controls.
private struct BlockEditor: View {
    @Environment(ToneLibrary.self) private var library
    let kind: ToneBlockKind

    var body: some View {
        let block = library.current[kind]
        let model = ToneCatalog.model(kind, id: block.modelID)
        let models = ToneCatalog.models(kind)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(kind.title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                if kind.canBypass {
                    Toggle("On", isOn: Binding(get: { block.enabled }, set: { library.setEnabled(kind, $0) }))
                        .toggleStyle(.switch)
                }
            }

            if models.count > 1 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                    ForEach(models) { m in
                        ModelCard(model: m, selected: m.id == model.id) { library.setModel(kind, m.id) }
                    }
                }
            }

            Text(model.note)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if kind == .cab && model.id == ToneCatalog.irLoaderID {
                IRSlotsView()
            }

            ParameterRow(kind: kind, model: model, knobSize: 64)
                .opacity(block.enabled || !kind.canBypass ? 1 : 0.45)
        }
        .padding(18)
        .glassPanel()
        .animation(.easeOut(duration: 0.15), value: model.id)
    }
}

/// The cab's two IR slots: pick from your loaded IRs, load a new file, or empty the slot.
/// What's in each slot is saved with the preset.
private struct IRSlotsView: View {
    @Environment(ToneLibrary.self) private var library
    @Environment(IRLibrary.self) private var impulses
    @State private var showingImporter = false
    /// The slot the file goes in. Kept apart from `showingImporter`, because SwiftUI sets that to
    /// false before it hands over the picked file.
    @State private var importSlot = 0
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<2, id: \.self) { slot in row(slot) }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.second)
            }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.wav, .aiff, .audio]) { result in
            let slot = importSlot
            switch result {
            case let .success(url):
                Task {
                    do {
                        let id = try await impulses.importFile(url)
                        library.setIR(slot, id)
                        errorMessage = nil
                    } catch {
                        errorMessage = "Couldn't load \(url.lastPathComponent): \(error.localizedDescription)"
                    }
                }
            case let .failure(error):
                errorMessage = error.localizedDescription
            }
        }
    }

    private func row(_ slot: Int) -> some View {
        let item = impulses.item(library.current.ir(slot))
        return HStack(spacing: 10) {
            Text("Slot \(slot + 1)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 44, alignment: .leading)
            Image(systemName: item == nil ? "waveform.slash" : "waveform")
                .foregroundStyle(item == nil ? Theme.textTertiary : Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(item?.name ?? (library.current.ir(slot) == nil ? "Empty" : "Missing IR file"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(item == nil ? Theme.textTertiary : Theme.textPrimary)
                    .lineLimit(1)
                if let item {
                    Text(String(format: "%.0f ms · %.1f kHz", item.seconds * 1000, item.sampleRate / 1000))
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer(minLength: 8)
            Menu {
                Button("Load IR file…") {
                    importSlot = slot
                    showingImporter = true
                }
                if !impulses.items.isEmpty {
                    Section("Your IRs") {
                        ForEach(impulses.items) { ir in
                            Button(ir.name) { library.setIR(slot, ir.id) }
                        }
                    }
                }
                if item != nil {
                    Divider()
                    Button("Empty this slot") { library.setIR(slot, nil) }
                }
            } label: {
                Text(item == nil ? "Load…" : "Change…")
            }
            .menuStyle(.button)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.control))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.panelStroke))
    }
}

private struct ModelCard: View {
    let model: ToneModel
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(selected ? Theme.onAccent : Theme.textPrimary)
                Text(model.short)
                    .font(.system(size: 10.5))
                    .foregroundStyle(selected ? Theme.onAccent.opacity(0.8) : Theme.textSecondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background {
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                if selected { shape.fill(Theme.accent) } else {
                    shape.fill(hovering ? Theme.controlHover : Theme.control).overlay(shape.strokeBorder(Theme.panelStroke))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Every control of a model: knobs, then switches and choices.
private struct ParameterRow: View {
    @Environment(ToneLibrary.self) private var library
    let kind: ToneBlockKind
    let model: ToneModel
    var knobSize: CGFloat

    var body: some View {
        let continuous = model.parameters.filter { $0.isContinuous && !$0.isEQBand }
        let discrete = model.parameters.filter { !$0.isContinuous }
        let bands = model.parameters.filter(\.isEQBand)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: knobSize * 0.35) {
                ForEach(continuous) { p in
                    Knob(parameter: p,
                         value: Binding(get: { library.value(kind, p.id) }, set: { library.setValue(kind, p.id, $0) }),
                         size: knobSize)
                        .opacity(inactive(p) ? 0.4 : 1)
                }
            }
            if !discrete.isEmpty {
                HStack(spacing: 18) {
                    ForEach(discrete) { p in discreteControl(p).opacity(inactive(p) ? 0.4 : 1) }
                }
            }
            if !bands.isEmpty {
                GraphicEQ(kind: kind, bands: bands)
                    .padding(.top, 6)
            }
        }
    }

    /// The delay's Time knob does nothing while synced, and the note value nothing while not.
    private func inactive(_ p: ToneParameter) -> Bool {
        guard kind == .delay else { return false }
        let synced = library.value(.delay, "sync") >= 0.5
        return (p.id == "ms" && synced) || (p.id == "division" && !synced)
    }

    @ViewBuilder private func discreteControl(_ p: ToneParameter) -> some View {
        let binding = Binding(get: { library.value(kind, p.id) }, set: { library.setValue(kind, p.id, $0) })
        switch p.kind {
        case .toggle:
            Toggle(p.name, isOn: Binding(get: { binding.wrappedValue >= 0.5 }, set: { binding.wrappedValue = $0 ? 1 : 0 }))
                .toggleStyle(.switch)
        case let .choice(options):
            let picker = Picker(p.name, selection: Binding(get: { Int(binding.wrappedValue.rounded()) }, set: { binding.wrappedValue = Double($0) })) {
                ForEach(options.indices, id: \.self) { Text(options[$0]).tag($0) }
            }
            if options.count <= 3 {
                picker.pickerStyle(.segmented).fixedSize()
            } else {
                picker.pickerStyle(.menu).fixedSize()
            }
        default:
            EmptyView()
        }
    }
}

// MARK: Delay and reverb

/// Always-visible delay and reverb controls, so the space can be set without leaving the amp.
private struct QuickEffectPanel: View {
    @Environment(ToneLibrary.self) private var library
    let kind: ToneBlockKind

    var body: some View {
        let block = library.current[kind]
        let model = ToneCatalog.model(kind, id: block.modelID)
        let models = ToneCatalog.models(kind)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(kind.title).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.textPrimary)
                Spacer()
                Toggle("", isOn: Binding(get: { block.enabled }, set: { library.setEnabled(kind, $0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            // A wrapping grid of model chips, so six reverbs still fit the panel's width.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(models) { m in
                    ModelChip(title: m.name, selected: m.id == model.id) { library.setModel(kind, m.id) }
                }
            }

            VStack(spacing: 8) {
                ForEach(model.parameters.filter { !$0.isEQBand }) { p in
                    QuickSlider(kind: kind, parameter: p)
                }
                if kind == .delay {
                    HStack {
                        Text("Tempo").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        Spacer()
                        TempoControl()
                    }
                }
            }
            .opacity(block.enabled ? 1 : 0.45)
        }
        .padding(16)
        .glassPanel()
    }
}

private struct ModelChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(selected ? Theme.onAccent : Theme.controlText)
                .frame(maxWidth: .infinity, minHeight: 26)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                    if selected { shape.fill(Theme.accent) } else {
                        shape.fill(hovering ? Theme.controlHover : Theme.control).overlay(shape.strokeBorder(Theme.panelStroke))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct QuickSlider: View {
    @Environment(ToneLibrary.self) private var library
    let kind: ToneBlockKind
    let parameter: ToneParameter

    var body: some View {
        let value = library.value(kind, parameter.id)
        HStack(spacing: 10) {
            Text(parameter.name)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 72, alignment: .leading)
            switch parameter.kind {
            case let .choice(options):
                Picker("", selection: Binding(get: { Int(value.rounded()) }, set: { library.setValue(kind, parameter.id, Double($0)) })) {
                    ForEach(options.indices, id: \.self) { Text(options[$0]).tag($0) }
                }
                .labelsHidden()
                Spacer(minLength: 0)
            case .toggle:
                Toggle("", isOn: Binding(get: { value >= 0.5 }, set: { library.setValue(kind, parameter.id, $0 ? 1 : 0) }))
                    .labelsHidden().toggleStyle(.switch)
                Spacer(minLength: 0)
            default:
                Slider(value: Binding(get: { value }, set: { library.setValue(kind, parameter.id, $0) }),
                       in: parameter.range)
                    .controlSize(.small)
                Text(parameter.format(value))
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 54, alignment: .trailing)
            }
        }
    }
}

/// Tempo for synced delay times: a stepper and tap tempo.
private struct TempoControl: View {
    @Environment(ToneLibrary.self) private var library
    @State private var taps: [Date] = []

    var body: some View {
        HStack(spacing: 6) {
            Stepper(value: Binding(get: { library.current.tempo }, set: { library.setTempo($0) }), in: 40...240, step: 1) {
                Text("\(Int(library.current.tempo)) BPM")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
            }
            Button("Tap") { tap() }
                .controlSize(.small)
                .help("Tap four times in time to set the tempo")
        }
    }

    private func tap() {
        let now = Date()
        taps = taps.filter { now.timeIntervalSince($0) < 3 } + [now]
        guard taps.count >= 2 else { return }
        let gaps = zip(taps.dropFirst(), taps).map { $0.timeIntervalSince($1) }
        let avg = gaps.reduce(0, +) / Double(gaps.count)
        if avg > 0 { library.setTempo(60 / avg) }
    }
}

// MARK: Graphic EQ

/// The cab’s 13-band graphic EQ: drag a band up or down, double-click it to flatten.
private struct GraphicEQ: View {
    @Environment(ToneLibrary.self) private var library
    let kind: ToneBlockKind
    let bands: [ToneParameter]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Cab EQ")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("13-band, ±12 dB")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Button("Flat") { for b in bands { library.setValue(kind, b.id, 0) } }
                    .controlSize(.small)
                    .disabled(bands.allSatisfy { abs(library.value(kind, $0.id)) < 0.05 })
            }
            HStack(spacing: 2) {
                ForEach(bands) { b in
                    EQBandSlider(parameter: b,
                                 value: Binding(get: { library.value(kind, b.id) }, set: { library.setValue(kind, b.id, $0) }))
                        .frame(width: 34)
                }
            }
            .frame(height: 170)
        }
        .padding(14)
        .fixedSize(horizontal: true, vertical: false)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.control.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.panelStroke))
    }
}

private struct EQBandSlider: View {
    let parameter: ToneParameter
    @Binding var value: Double
    @State private var dragging = false

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let h = geo.size.height
                let mid = geo.size.width / 2
                let y = 8 + (h - 16) * (1 - (value + 12) / 24)
                let zero = 8 + (h - 16) * 0.5
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Theme.textTertiary.opacity(0.6))
                        .frame(width: 14, height: 1)
                        .position(x: mid, y: zero)
                    Capsule().fill(Theme.panelStroke)
                        .frame(width: 4, height: h - 16)
                        .position(x: mid, y: h / 2)
                    Rectangle().fill(Theme.accent)
                        .frame(width: 4, height: abs(y - zero))
                        .position(x: mid, y: (y + zero) / 2)
                    Circle()
                        .fill(dragging ? Theme.accent : Theme.control)
                        .overlay(Circle().strokeBorder(Theme.accent, lineWidth: 2))
                        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                        .frame(width: 14, height: 14)
                        .position(x: mid, y: y)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        let v = (1 - (g.location.y - 8) / (h - 16)) * 24 - 12
                        value = parameter.clamp((v * 2).rounded() / 2)
                    }
                    .onEnded { _ in dragging = false })
                .onTapGesture(count: 2) { value = 0 }
            }
            Text(parameter.name)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
            Text(abs(value) < 0.05 ? "0" : String(format: "%+.1f", value))
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(abs(value) < 0.05 ? Theme.textTertiary : Theme.accent)
        }
        .help("\(parameter.name) Hz. Drag up or down; double-click for 0 dB.")
    }
}

// MARK: Knob

/// An amp-style rotary knob. Drag up or down to turn (hold Option for fine steps), scroll to nudge,
/// double-click to reset.
struct Knob: View {
    let parameter: ToneParameter
    @Binding var value: Double
    var size: CGFloat = 60

    @State private var dragStart: Double?
    @State private var hovering = false

    private var fraction: Double {
        let r = parameter.range
        return (value - r.lowerBound) / (r.upperBound - r.lowerBound)
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                // Track and value arc over 270°, starting at the lower left.
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(Theme.panelStroke, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle()
                    .trim(from: 0, to: 0.75 * fraction)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle()
                    .fill(LinearGradient(colors: [Theme.controlHover, Theme.control], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(Theme.panelStroke))
                    .shadow(color: .black.opacity(hovering ? 0.18 : 0.1), radius: 4, y: 2)
                    .padding(size * 0.14)
                Capsule()
                    .fill(Theme.textPrimary)
                    .frame(width: 3, height: size * 0.2)
                    .offset(y: -size * 0.2)
                    .rotationEffect(.degrees(-135 + 270 * fraction))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(drag)
            .onTapGesture(count: 2) { value = parameter.defaultValue }
            .onHover { hovering = $0 }
            .help("Drag up or down. Hold Option for fine control. Double-click to reset.")

            Text(parameter.format(value))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(dragStart == nil ? Theme.textPrimary : Theme.accent)
            Text(parameter.name)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
        .frame(minWidth: size + 8)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { g in
                if dragStart == nil { dragStart = value }
                let fine = NSEvent.modifierFlags.contains(.option)
                let span = parameter.range.upperBound - parameter.range.lowerBound
                let delta = Double(-g.translation.height + g.translation.width * 0.3) / (fine ? 800 : 180) * span
                value = parameter.clamp((dragStart ?? value) + delta)
            }
            .onEnded { _ in dragStart = nil }
    }
}
