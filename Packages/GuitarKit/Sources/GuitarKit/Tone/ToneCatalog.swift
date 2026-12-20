import Foundation

/// The blocks of the listen-back chain, in signal order.
public enum ToneBlockKind: String, Codable, CaseIterable, Sendable, Identifiable, CodingKeyRepresentable {
    case input, comp, drive, amp, cab, delay, reverb, output

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .input: return "Input"
        case .comp: return "Comp"
        case .drive: return "Boost / OD"
        case .amp: return "Amp"
        case .cab: return "Cab + EQ"
        case .delay: return "Delay"
        case .reverb: return "Reverb"
        case .output: return "Output"
        }
    }

    /// Blocks that can be switched off. Input, amp, cab and output are always in the chain.
    public var canBypass: Bool {
        switch self {
        case .comp, .drive, .delay, .reverb: return true
        default: return false
        }
    }
}

/// One control on a model.
public struct ToneParameter: Sendable, Identifiable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// A 0…10 amp-style knob.
        case knob
        case percent
        case milliseconds
        case seconds
        case decibels
        case toggle
        case choice([String])
    }

    public let id: String
    public let name: String
    public let kind: Kind
    public let range: ClosedRange<Double>
    public let defaultValue: Double

    public init(_ id: String, _ name: String, _ kind: Kind, _ range: ClosedRange<Double>, _ defaultValue: Double) {
        self.id = id; self.name = name; self.kind = kind; self.range = range; self.defaultValue = defaultValue
    }

    static func knob(_ id: String, _ name: String, _ value: Double) -> ToneParameter { .init(id, name, .knob, 0...10, value) }
    static func percent(_ id: String, _ name: String, _ value: Double) -> ToneParameter { .init(id, name, .percent, 0...100, value) }
    static func toggle(_ id: String, _ name: String, _ on: Bool) -> ToneParameter { .init(id, name, .toggle, 0...1, on ? 1 : 0) }
    static func choice(_ id: String, _ name: String, _ options: [String], _ index: Int) -> ToneParameter {
        .init(id, name, .choice(options), 0...Double(options.count - 1), Double(index))
    }

    /// A band of the cab's graphic EQ (drawn as a slider bank, not a knob).
    public var isEQBand: Bool { id.hasPrefix("eq") }

    public var isContinuous: Bool {
        switch kind {
        case .toggle, .choice: return false
        default: return true
        }
    }

    public func clamp(_ v: Double) -> Double {
        let c = min(max(v, range.lowerBound), range.upperBound)
        return isContinuous ? c : c.rounded()
    }

    /// The value as the player reads it, such as "6.5", "25%", "120 ms", "−3 dB" or "On".
    public func format(_ v: Double) -> String {
        switch kind {
        case .knob: return String(format: "%.1f", v)
        case .percent: return "\(Int(v.rounded()))%"
        case .milliseconds: return range.upperBound <= 10 ? String(format: "%.2f ms", v) : "\(Int(v.rounded())) ms"
        case .seconds: return String(format: v < 10 ? "%.1f s" : "%.0f s", v)
        case .decibels:
            if id == "gate" && v <= range.lowerBound { return "Off" }
            let r = (v * 10).rounded() / 10
            return (r > 0 ? "+" : r < 0 ? "−" : "") + String(format: "%.1f dB", abs(r))
        case .toggle: return v >= 0.5 ? "On" : "Off"
        case let .choice(options): return options[min(max(Int(v.rounded()), 0), options.count - 1)]
        }
    }
}

/// One selectable model of a block, such as an amp or a reverb type.
public struct ToneModel: Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    /// A few words under the name: the style it's based on.
    public let short: String
    public let note: String
    public let parameters: [ToneParameter]

    public func parameter(_ id: String) -> ToneParameter? { parameters.first { $0.id == id } }
}

public enum ToneCatalog {
    public static let delayDivisions = ["1/8", "1/8 dotted", "1/4", "1/4 dotted", "1/2"]
    /// Length of each division in quarter notes.
    static let delayBeats: [Double] = [0.5, 0.75, 1, 1.5, 2]

    public static func models(_ kind: ToneBlockKind) -> [ToneModel] {
        switch kind {
        case .input: return input
        case .comp: return comp
        case .drive: return drive
        case .amp: return amps
        case .cab: return cabs
        case .delay: return delays
        case .reverb: return reverbs
        case .output: return output
        }
    }

    public static func model(_ kind: ToneBlockKind, id: String) -> ToneModel {
        let list = models(kind)
        return list.first { $0.id == id } ?? list[0]
    }

    public static func modelIndex(_ kind: ToneBlockKind, id: String) -> Int {
        models(kind).firstIndex { $0.id == id } ?? 0
    }

    static let input = [
        ToneModel(id: "di", name: "Clean DI", short: "Your guitar, straight in",
                  note: "The clean signal the app listens to. The gate only affects what you hear, never detection.",
                  parameters: [.init("level", "Input level", .decibels, -12...12, 0),
                               .init("gate", "Noise gate", .decibels, -96...(-30), -96)]),
    ]

    static let comp = [
        ToneModel(id: "optical", name: "Studio Optical", short: "Smooth, slow leveling",
                  note: "Optical studio compressor: evens out clean picking without killing the attack.",
                  parameters: [.knob("peak", "Peak reduction", 4.5), .knob("gain", "Gain", 5), .percent("blend", "Blend", 70)]),
        ToneModel(id: "squash", name: "Pedal Squash", short: "Snappy country squash",
                  note: "Classic pedal-style squeeze for chicken picking and funk.",
                  parameters: [.knob("sustain", "Sustain", 6), .knob("attack", "Attack", 4), .knob("level", "Level", 5)]),
    ]

    static let drive = [
        ToneModel(id: "boost", name: "Clean Boost", short: "Flat volume lift",
                  note: "Pushes the amp harder without changing the tone. Great as a solo switch.",
                  parameters: [.knob("boost", "Boost", 6), .knob("bright", "Bright", 4)]),
        ToneModel(id: "greenmid", name: "Green Mid Drive", short: "Mid-hump screamer style",
                  note: "Tightens the low end and adds mids in front of a high-gain amp: the classic solo trick.",
                  parameters: [.knob("drive", "Drive", 2), .knob("tone", "Tone", 5.5), .knob("level", "Level", 8)]),
        ToneModel(id: "transparent", name: "Transparent Drive", short: "Keeps the amp’s voice",
                  note: "Adds grit and push while keeping your amp’s character.",
                  parameters: [.knob("gain", "Gain", 3.5), .knob("treble", "Treble", 5), .knob("output", "Output", 7)]),
    ]

    static let amps = [
        ToneModel(id: "blackpanel", name: "’65 Black-panel Clean", short: "Twin / Deluxe Reverb reissue style",
                  note: "Sparkling American clean with lots of headroom; spring reverb built in.",
                  parameters: [.knob("volume", "Volume", 4), .knob("treble", "Treble", 6.5), .knob("middle", "Middle", 5),
                               .knob("bass", "Bass", 4.5), .knob("reverb", "Reverb", 3), .toggle("bright", "Bright", true)]),
        ToneModel(id: "plexi", name: "Brit Plexi Crunch", short: "’68 British plexi style",
                  note: "Edge-of-breakup crunch that cleans up with your guitar’s volume.",
                  parameters: [.knob("volume", "Volume", 6), .knob("presence", "Presence", 5), .knob("bass", "Bass", 5),
                               .knob("middle", "Middle", 7), .knob("treble", "Treble", 6)]),
        ToneModel(id: "uber", name: "German Über Lead", short: "Überschall style",
                  note: "Huge, dark, saturated German high gain with a tight low end.",
                  parameters: [.knob("gain", "Gain", 7), .knob("bass", "Bass", 5), .knob("middle", "Middle", 6),
                               .knob("treble", "Treble", 5.5), .knob("presence", "Presence", 5), .knob("master", "Master", 5)]),
        ToneModel(id: "red51", name: "Red-channel 51", short: "5150 lead-channel style",
                  note: "Aggressive, fizz-free lead channel that loves fast picking.",
                  parameters: [.knob("gain", "Pre-gain", 6.5), .knob("bass", "Low", 5.5), .knob("middle", "Mid", 5),
                               .knob("treble", "High", 6), .knob("presence", "Presence", 5), .knob("resonance", "Resonance", 6)]),
        ToneModel(id: "rectified", name: "Rectified Modern", short: "Triple Rectifier style",
                  note: "Wide, scooped modern rectifier tone; switch to Vintage for more mids.",
                  parameters: [.knob("gain", "Gain", 7), .knob("treble", "Treble", 6), .knob("middle", "Mid", 4),
                               .knob("bass", "Bass", 6), .knob("presence", "Presence", 5.5),
                               .choice("mode", "Mode", ["Modern", "Vintage"], 0)]),
    ]

    private static func cabParameters(_ distance: Double, _ position: Double, _ room: Double) -> [ToneParameter] {
        [.knob("distance", "Mic distance", distance), .knob("position", "Mic position", position), .knob("room", "Room", room)]
            + cabEQBands.indices.map { ToneParameter(eqID($0), eqLabel($0), .decibels, -12...12, 0) }
    }

    /// Centre frequencies of the cab's 13-band graphic EQ, in Hz.
    public static let cabEQBands: [Double] = [63, 100, 160, 250, 400, 500, 630, 1000, 1600, 2500, 4000, 6300, 10000]
    public static func eqID(_ band: Int) -> String { "eq\(band)" }
    public static func eqLabel(_ band: Int) -> String {
        let f = cabEQBands[band]
        return f >= 1000 ? (f.truncatingRemainder(dividingBy: 1000) == 0 ? "\(Int(f / 1000))k" : String(format: "%.1fk", f / 1000)) : "\(Int(f))"
    }

    static let cabs = [
        ToneModel(id: "212alnico", name: "2×12 Open Back, Alnico", short: "Classic clean pairing",
                  note: "Open-back 2×12 with alnico American speakers: airy, bell-like cleans. Mic position runs from the cap (bright) to the edge (warm).",
                  parameters: cabParameters(3, 4, 2)),
        ToneModel(id: "112ceramic", name: "1×12 Open Back, Ceramic", short: "Deluxe-style combo",
                  note: "Small open-back combo: warm, focused, a little boxy.",
                  parameters: cabParameters(3, 5, 2)),
        ToneModel(id: "412green", name: "4×12 Greenback-style", short: "25 W British, warm mids",
                  note: "Vintage British closed back: smooth, warm crunch.",
                  parameters: cabParameters(2, 4.5, 1.5)),
        ToneModel(id: "412brit30", name: "4×12 British 30 W", short: "Modern high-gain staple",
                  note: "The tight, aggressive 30 W British speaker most high-gain amps are paired with.",
                  parameters: cabParameters(2, 5.5, 1)),
        ToneModel(id: "412rect", name: "4×12 Oversize Rectifier", short: "Deep, big low end",
                  note: "Oversized closed-back 4×12 with 30 W British speakers: the rectifier-style pairing.",
                  parameters: cabParameters(2.5, 5, 1)),
        ToneModel(id: irLoaderID, name: "Your IRs", short: "Two IR slots, blended",
                  note: "Load your own cab impulse responses (WAV or AIFF). Both slots play together, each at its own level; set one to the bottom to hear the other alone. Auto-align lines up where the two IRs start; flip slot 2\u{2019}s phase or nudge its delay if the blend sounds thin. The EQ works on the result.",
                  parameters: [ToneParameter("levelA", "Slot 1 level", .decibels, -30...6, 0),
                               ToneParameter("levelB", "Slot 2 level", .decibels, -30...6, 0),
                               ToneParameter("delayB", "Slot 2 delay", .milliseconds, 0...2, 0),
                               .toggle("alignB", "Auto-align", true),
                               .toggle("invertB", "Slot 2 phase invert", false)]
                      + cabEQBands.indices.map { ToneParameter(eqID($0), eqLabel($0), .decibels, -12...12, 0) }),
    ]

    /// The cab model that plays the player's own impulse responses.
    public static let irLoaderID = "irloader"

    /// Delay controls, in the order the engine reads them: time, sync, division, feedback, mix,
    /// the model's own control, ping-pong.
    private static func delayParameters(ms: Double, division: Int, feedback: Double, mix: Double,
                                        _ own: ToneParameter) -> [ToneParameter] {
        [.init("ms", "Time", .milliseconds, 20...2000, ms),
         .toggle("sync", "Tempo sync", false),
         .choice("division", "Note value", delayDivisions, division),
         .percent("feedback", "Feedback", feedback), .percent("mix", "Mix", mix), own,
         .toggle("pingpong", "Ping-pong", false)]
    }

    static let delays = [
        ToneModel(id: "digital", name: "Digital", short: "Clean, precise repeats",
                  note: "Crisp, clear repeats. Turn on ping-pong to bounce them between left and right on a stereo output.",
                  parameters: delayParameters(ms: 375, division: 1, feedback: 25, mix: 20, .knob("tone", "Tone", 6))),
        ToneModel(id: "tape", name: "Tape Echo", short: "Warm, wobbly, saturating",
                  note: "Tape echo with gentle wow and flutter. Repeats get darker and grittier as they fade.",
                  parameters: delayParameters(ms: 320, division: 2, feedback: 20, mix: 15, .knob("wow", "Wow", 3))),
        ToneModel(id: "analog", name: "Analog", short: "Dark, sits behind solos",
                  note: "Bucket-brigade style repeats that stay out of the way of a lead.",
                  parameters: delayParameters(ms: 450, division: 3, feedback: 35, mix: 20, .knob("tone", "Tone", 4.5))),
    ]

    static let reverbs = [
        ToneModel(id: "spring", name: "Spring", short: "’65 amp tank",
                  note: "The drippy spring tank of a vintage American amp.",
                  parameters: [.knob("dwell", "Dwell", 4), .percent("mix", "Mix", 25), .knob("tone", "Tone", 5.5)]),
        ToneModel(id: "plate", name: "Plate", short: "Bright and smooth",
                  note: "Studio plate: wide and smooth without muddying chords.",
                  parameters: [.init("decay", "Decay", .seconds, 0.3...8, 2.2), .init("predelay", "Pre-delay", .milliseconds, 0...200, 20),
                               .percent("mix", "Mix", 22), .knob("tone", "Tone", 5.5)]),
        ToneModel(id: "room", name: "Room", short: "Natural, tight",
                  note: "A small room that adds space without a long tail.",
                  parameters: [.init("decay", "Decay", .seconds, 0.2...3, 0.8), .init("predelay", "Pre-delay", .milliseconds, 0...100, 8),
                               .percent("mix", "Mix", 15), .knob("tone", "Tone", 5)]),
        ToneModel(id: "hall", name: "Hall", short: "Long, lush lead tail",
                  note: "Big hall for soaring solos.",
                  parameters: [.init("decay", "Decay", .seconds, 0.5...10, 3.4), .init("predelay", "Pre-delay", .milliseconds, 0...200, 30),
                               .percent("mix", "Mix", 18), .knob("tone", "Tone", 4.5)]),
        ToneModel(id: "chamber", name: "Chamber", short: "Rich, roomy studio echo chamber",
                  note: "A live echo chamber: more space than a room, warmer and denser than a hall.",
                  parameters: [.init("decay", "Decay", .seconds, 0.4...6, 1.9), .init("predelay", "Pre-delay", .milliseconds, 0...150, 15),
                               .percent("mix", "Mix", 20), .knob("tone", "Tone", 5)]),
        ToneModel(id: "bloom", name: "Bloom", short: "Slow-swelling ambient wash",
                  note: "A huge, shimmering space that swells up behind your notes. Bloom sets how slowly it builds.",
                  parameters: [.init("decay", "Decay", .seconds, 1...20, 7), .knob("bloom", "Bloom", 6),
                               .percent("mix", "Mix", 25), .knob("tone", "Tone", 5)]),
    ]

    static let output = [
        ToneModel(id: "main", name: "Monitor", short: "To your speakers or headphones",
                  note: "Choose the output device and channels at the top of the window.",
                  parameters: [.init("level", "Level", .decibels, -30...6, 0)]),
    ]
}

/// The settings of one block: whether it's on, which model, and each model's knob values
/// (kept per model, so switching back restores what you had).
public struct ToneBlock: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var modelID: String
    public var values: [String: [String: Double]]

    public init(enabled: Bool = true, modelID: String, values: [String: [String: Double]] = [:]) {
        self.enabled = enabled; self.modelID = modelID; self.values = values
    }

    public func value(_ kind: ToneBlockKind, _ parameter: String) -> Double {
        let model = ToneCatalog.model(kind, id: modelID)
        let def = model.parameter(parameter)?.defaultValue ?? 0
        return values[model.id]?[parameter] ?? def
    }

    public mutating func setValue(_ kind: ToneBlockKind, _ parameter: String, _ v: Double) {
        let model = ToneCatalog.model(kind, id: modelID)
        guard let p = model.parameter(parameter) else { return }
        values[model.id, default: [:]][parameter] = p.clamp(v)
    }
}

/// A complete sound: every block, plus the tempo the delay syncs to.
public struct TonePreset: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var summary: String
    public var detail: String
    public var isFactory: Bool
    public var tempo: Double
    public var blocks: [ToneBlockKind: ToneBlock]
    /// The impulse responses in the cab's two IR slots (ids in the app's IR library).
    public var irSlots: [UUID?]?

    public init(id: UUID = UUID(), name: String, summary: String = "", detail: String = "", isFactory: Bool = false,
                tempo: Double = 120, blocks: [ToneBlockKind: ToneBlock]) {
        self.id = id; self.name = name; self.summary = summary; self.detail = detail
        self.isFactory = isFactory; self.tempo = tempo; self.blocks = blocks
    }

    /// The IR in cab slot 0 or 1.
    public func ir(_ slot: Int) -> UUID? {
        guard let slots = irSlots, slots.indices.contains(slot) else { return nil }
        return slots[slot]
    }

    public mutating func setIR(_ slot: Int, _ id: UUID?) {
        var slots = irSlots ?? [nil, nil]
        while slots.count < 2 { slots.append(nil) }
        guard slots.indices.contains(slot) else { return }
        slots[slot] = id
        irSlots = slots
    }

    public subscript(kind: ToneBlockKind) -> ToneBlock {
        get { blocks[kind] ?? ToneBlock(enabled: !kind.canBypass, modelID: ToneCatalog.models(kind)[0].id) }
        set { blocks[kind] = newValue }
    }

    /// A short line like "’65 black-panel · comp · delay · spring", built from the chain.
    public var chainSummary: String {
        var parts = [ToneCatalog.model(.amp, id: self[.amp].modelID).name]
        for kind in [ToneBlockKind.comp, .drive, .delay, .reverb] where self[kind].enabled {
            parts.append(ToneCatalog.model(kind, id: self[kind].modelID).name.lowercased())
        }
        return parts.joined(separator: " · ")
    }

    private static func block(_ kind: ToneBlockKind, _ model: String, on: Bool = true, _ values: [String: Double] = [:]) -> (ToneBlockKind, ToneBlock) {
        (kind, ToneBlock(enabled: on, modelID: model, values: values.isEmpty ? [:] : [model: values]))
    }

    public static let studioClean = TonePreset(
        id: UUID(uuidString: "6A1B0C2E-0001-4F00-8000-000000000001")!,
        name: "Studio Clean", summary: "’65 black-panel · comp · delay · spring",
        detail: "Glassy black-panel clean with a gentle squeeze, dotted-eighth echoes and spring reverb.",
        isFactory: true,
        blocks: Dictionary(uniqueKeysWithValues: [
            block(.input, "di", ["gate": -80]),
            block(.comp, "optical"),
            block(.drive, "boost", on: false),
            block(.amp, "blackpanel"),
            block(.cab, "212alnico"),
            block(.delay, "digital"),
            block(.reverb, "spring"),
            block(.output, "main"),
        ]))

    public static let edgeOfBreakup = TonePreset(
        id: UUID(uuidString: "6A1B0C2E-0002-4F00-8000-000000000002")!,
        name: "Edge of Breakup", summary: "Plexi crunch · tape echo · room",
        detail: "Cleans up when you play soft, breaks up when you dig in.",
        isFactory: true,
        blocks: Dictionary(uniqueKeysWithValues: [
            block(.input, "di", ["gate": -76]),
            block(.comp, "optical", on: false),
            block(.drive, "transparent", on: false),
            block(.amp, "plexi"),
            block(.cab, "412green"),
            block(.delay, "tape"),
            block(.reverb, "room"),
            block(.output, "main"),
        ]))

    public static let hardRockLead = TonePreset(
        id: UUID(uuidString: "6A1B0C2E-0003-4F00-8000-000000000003")!,
        name: "Hard Rock Lead", summary: "Über lead · mid drive · analog · hall",
        detail: "Saturated lead for fast runs. The mid drive tightens it up for solos.",
        isFactory: true,
        blocks: Dictionary(uniqueKeysWithValues: [
            block(.input, "di", ["gate": -64]),
            block(.comp, "optical", on: false),
            block(.drive, "greenmid"),
            block(.amp, "uber"),
            block(.cab, "412brit30"),
            block(.delay, "analog"),
            block(.reverb, "hall"),
            block(.output, "main"),
        ]))

    public static let factory = [studioClean, edgeOfBreakup, hardRockLead]
}
