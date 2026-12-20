import Foundation
import XCTest
@testable import GuitarKit

final class ToneTests: XCTestCase {
    let sr = 48000.0

    /// A DI-level test performance: chords, then a single-note run, peaking near −8 dBFS
    /// like a real guitar into an interface.
    func performance(rate: Double = 48000) -> [Float] {
        var notes: [GuitarSynth.Note] = []
        notes += GuitarSynth.strum(midiNotes: [40, 47, 52, 56, 59, 64], at: 0.1)            // E
        notes += GuitarSynth.strum(midiNotes: [45, 52, 57, 61, 64], at: 1.6)                // A
        notes += GuitarSynth.strum(midiNotes: [40, 47, 52], at: 3.0)                        // E5
        notes += GuitarSynth.strum(midiNotes: [43, 50, 55], at: 3.5)                        // G5
        let run = [64, 67, 69, 71, 74, 76, 74, 71, 69, 67, 64, 62, 64]
        for (i, m) in run.enumerated() { notes.append(.init(midi: Double(m), start: 4.2 + Double(i) * 0.12, velocity: 0.8)) }
        var synth = GuitarSynth(sampleRate: rate)
        synth.sustain = 2.5
        var x = synth.render(notes, duration: 6.5)
        let peak = x.map(abs).max() ?? 1
        for i in x.indices { x[i] *= 0.4 / peak }
        return x
    }

    func rmsDB(_ x: [Float], from: Int = 0) -> Double {
        var s = 0.0
        for v in x[from...] { s += Double(v * v) }
        return 10 * log10(max(s / Double(max(x.count - from, 1)), 1e-20))
    }

    func testToneStackKnobsDoWhatTheySay() {
        for comps in [ToneStack.Components.blackface, .british, .german, .redChannel, .rectified] {
            var flat = ToneStack(), bass = ToneStack(), treble = ToneStack(), mid = ToneStack()
            flat.set(comps, treble: 0.5, middle: 0.5, bass: 0.5, sampleRate: sr)
            bass.set(comps, treble: 0.5, middle: 0.5, bass: 1, sampleRate: sr)
            treble.set(comps, treble: 1, middle: 0.5, bass: 0.5, sampleRate: sr)
            mid.set(comps, treble: 0.5, middle: 1, bass: 0.5, sampleRate: sr)
            XCTAssertGreaterThan(bass.magnitude(at: 80, sampleRate: sr), flat.magnitude(at: 80, sampleRate: sr) * 1.1)
            XCTAssertGreaterThan(treble.magnitude(at: 5000, sampleRate: sr), flat.magnitude(at: 5000, sampleRate: sr) * 1.2)
            XCTAssertGreaterThan(mid.magnitude(at: 600, sampleRate: sr), flat.magnitude(at: 600, sampleRate: sr) * 1.1)
            // Stable: an impulse dies away.
            var t = flat
            var tailEnergy: Float = 0
            for i in 0..<20000 { let y = t.process(i == 0 ? 1 : 0); if i > 15000 { tailEnergy += y * y } }
            XCTAssertLessThan(tailEnergy, 1e-8)
        }
    }

    func testOversamplerIsTransparentInBand() {
        let os = Oversampler()
        let n = 4800
        let x = (0..<n).map { Float(0.5 * sin(2 * Double.pi * 1000 * Double($0) / sr)) }
        var hi = [Float](repeating: 0, count: n * 4), y = [Float](repeating: 0, count: n)
        x.withUnsafeBufferPointer { xb in hi.withUnsafeMutableBufferPointer { hb in os.up(xb.baseAddress!, count: n, into: hb.baseAddress!) } }
        hi.withUnsafeBufferPointer { hb in y.withUnsafeMutableBufferPointer { yb in os.down(hb.baseAddress!, count: n, into: yb.baseAddress!) } }
        let gain = rmsDB(y, from: 1000) - rmsDB(x, from: 1000)
        print("oversampler 1 kHz gain \(gain) dB, latency \(os.latencyBaseSamples) samples")
        XCTAssertLessThan(abs(gain), 0.1)
    }

    func testConvolverMatchesDirectConvolution() {
        var rng = SplitMix(seed: 5)
        let ir = (0..<1500).map { _ in Float(rng.unit() - 0.5) * 0.2 }
        let x = (0..<6000).map { _ in Float(rng.unit() - 0.5) }
        let conv = Convolver(maxLength: 2048)
        conv.setImpulseResponse(ir)
        var y = [Float](repeating: 0, count: x.count)
        // Uneven block sizes, as a device might deliver.
        var i = 0
        let sizes = [37, 128, 5, 512, 64, 200]
        var k = 0
        // The IR swap happens at the first block boundary; feed one block of silence first.
        var silence = [Float](repeating: 0, count: 64)
        silence.withUnsafeMutableBufferPointer { s in conv.process(s.baseAddress!, s.baseAddress!, count: 64) }
        while i < x.count {
            let n = min(sizes[k % sizes.count], x.count - i); k += 1
            x.withUnsafeBufferPointer { xb in y.withUnsafeMutableBufferPointer { yb in conv.process(xb.baseAddress! + i, yb.baseAddress! + i, count: n) } }
            i += n
        }
        var maxErr: Float = 0
        for n in 0..<x.count {
            var acc: Float = 0
            for t in 0..<min(ir.count, n + 1) { acc += ir[t] * x[n - t] }
            maxErr = max(maxErr, abs(acc - y[n]))
        }
        print("convolver max error \(maxErr)")
        XCTAssertLessThan(maxErr, 1e-3)
    }

    func testCabinetResponses() {
        for model in 0..<5 {
            let ir = CabinetDesigner.impulseResponse(model: model, distance: 3, position: 5, room: 1, sampleRate: sr)
            func mag(_ f: Double) -> Double {
                var re = 0.0, im = 0.0
                for (n, h) in ir.enumerated() { re += Double(h) * cos(2 * .pi * f * Double(n) / sr); im -= Double(h) * sin(2 * .pi * f * Double(n) / sr) }
                return 20 * log10(max(sqrt(re * re + im * im), 1e-12))
            }
            let m = [60, 120, 500, 1000, 2500, 5000, 10000].map(mag)
            print("cab \(model): " + zip([60, 120, 500, 1000, 2500, 5000, 10000], m).map { "\($0) Hz \(String(format: "%.1f", $1))" }.joined(separator: ", "))
            XCTAssertGreaterThan((m[2] + m[4]) / 2, m[6] + 24, "cab \(model) must roll off the fizz")
            XCTAssertLessThan(abs(m[3]), 9)
        }
    }

    func testDelayTimingFollowsTempo() {
        let d = DelayProcessor(sampleRate: sr)
        d.configure(model: 0, values: SIMD8<Float>(375, 1, 2, 0, 100, 10, 0, 0), tempo: 120)   // synced 1/4 at 120 = 0.5 s
        var peakAt = 0
        var peak: Float = 0
        for i in 0..<Int(sr) {
            let y = d.process(i == 0 ? 1 : 0)
            if abs(y) > peak { peak = abs(y); peakAt = i }
        }
        print("delay echo at \(peakAt) samples")
        XCTAssertLessThan(abs(peakAt - 24000), 4)
    }

    func testDelayTimeKnob() {
        let d = DelayProcessor(sampleRate: sr)
        d.configure(model: 0, values: SIMD8<Float>(250, 0, 2, 0, 100, 10, 0, 0), tempo: 120)   // free 250 ms
        var peakAt = 0
        var peak: Float = 0
        for i in 0..<Int(sr) {
            let y = d.process(i == 0 ? 1 : 0)
            if abs(y) > peak { peak = abs(y); peakAt = i }
        }
        XCTAssertLessThan(abs(peakAt - 12000), 4)
    }

    func testPingPongAlternatesSides() {
        let d = DelayProcessor(sampleRate: sr)
        d.configure(model: 0, values: SIMD8<Float>(200, 0, 0, 50, 100, 10, 1, 0), tempo: 120)
        let period = Int(sr * 0.2)
        var energy = [(l: Float, r: Float)](repeating: (0, 0), count: 4)
        for i in 0..<(period * 5) {
            var l: Float = 0, r: Float = 0
            d.process(i == 0 ? 1 : 0, &l, &r)
            let k = (i + period / 2) / period - 1   // repeat number, 0 = first echo
            if k >= 0 && k < 4 { energy[k].l += l * l; energy[k].r += r * r }
        }
        print("ping-pong repeats (L, R): \(energy)")
        for k in 0..<4 {
            if k % 2 == 0 { XCTAssertGreaterThan(energy[k].l, energy[k].r * 100) } else { XCTAssertGreaterThan(energy[k].r, energy[k].l * 100) }
        }
        // Each repeat is quieter than the last, as without ping-pong.
        XCTAssertLessThan(energy[1].r, energy[0].l)
        XCTAssertLessThan(energy[2].l, energy[1].r)
    }

    func testBloomSwellsMoreSlowlyThanHall() {
        func peakTime(_ model: Int, _ values: SIMD8<Float>) -> Double {
            let r = FDNReverb(sampleRate: sr)
            r.configure(model: model, values: values)
            var best = 0.0, at = 0
            var block = 0.0
            for i in 0..<Int(sr * 3) {
                var l: Float = 0, rr: Float = 0
                r.process(i < 64 ? 1 : 0, &l, &rr)
                block += Double(l * l + rr * rr)
                if i % 2400 == 2399 { if block > best { best = block; at = i }; block = 0 }
            }
            return Double(at) / sr
        }
        let hall = peakTime(3, SIMD8<Float>(7, 0, 100, 5, 0, 0, 0, 0))
        let bloom = peakTime(5, SIMD8<Float>(7, 8, 100, 5, 0, 0, 0, 0))
        print("energy peak: hall \(hall) s, bloom \(bloom) s")
        XCTAssertGreaterThan(bloom, hall + 0.15)
    }

    func testCabEQBoostsItsBand() {
        func level(_ gain: Double) -> Double {
            var p = TonePreset.studioClean
            for k in [ToneBlockKind.comp, .delay, .reverb] { p[k].enabled = false }
            p[.input].setValue(.input, "gate", -96)
            p[.cab].setValue(.cab, ToneCatalog.eqID(ToneCatalog.cabEQBands.firstIndex(of: 1000)!), gain)   // 1 kHz
            let chain = ToneChain(sampleRate: sr)
            chain.update(p)
            let n = Int(sr)
            let x = (0..<n).map { Float(0.01 * sin(2 * Double.pi * 1000 * Double($0) / sr)) }
            let out = chain.render(x).left
            let tail = out[(n / 2)...]
            return 10 * log10(tail.reduce(0) { $0 + Double($1 * $1) } / Double(tail.count))
        }
        let flat = level(0), boosted = level(9)
        print("1 kHz through the chain: flat \(flat) dB, +9 dB band \(boosted) dB")
        XCTAssertGreaterThan(boosted - flat, 6)
        XCTAssertLessThan(boosted - flat, 11)
    }

    func testIRSlotsBlendAndTakeTheEQ() {
        // Two made-up IRs at 44.1 kHz: a bright click and a dark, decaying one.
        let a = UUID(), b = UUID()
        ImpulseStore.shared.set(a, .init(samples: [1] + [Float](repeating: 0, count: 99), sampleRate: 44100))
        ImpulseStore.shared.set(b, .init(samples: (0..<2000).map { Float(exp(-Double($0) / 300)) * 0.1 }, sampleRate: 44100))
        let r = ImpulseStore.resample([1, 0, 0, 0], from: 44100, to: 48000)
        XCTAssertEqual(r.count, 4)
        func level(_ slots: [UUID?], levelB: Double = 0, eq: Double = 0) -> Double {
            var p = TonePreset.studioClean
            for k in [ToneBlockKind.comp, .delay, .reverb] { p[k].enabled = false }
            p[.input].setValue(.input, "gate", -96)
            p[.cab].modelID = ToneCatalog.irLoaderID
            p[.cab].setValue(.cab, "levelB", levelB)
            p[.cab].setValue(.cab, ToneCatalog.eqID(ToneCatalog.cabEQBands.firstIndex(of: 1000)!), eq)
            for (i, id) in slots.enumerated() { p.setIR(i, id) }
            let chain = ToneChain(sampleRate: sr)
            chain.update(p)
            let n = Int(sr)
            let x = (0..<n).map { Float(0.01 * sin(2 * Double.pi * 1000 * Double($0) / sr)) }
            let out = chain.render(x).left
            let tail = out[(n / 2)...]
            return 10 * log10(tail.reduce(0) { $0 + Double($1 * $1) } / Double(tail.count) + 1e-30)
        }
        let empty = level([]), one = level([a]), both = level([a, b]), bQuiet = level([a, b], levelB: -30), boosted = level([a], eq: 9)
        print("IR slots at 1 kHz: empty \(empty), slot 1 \(one), both \(both), slot 2 at -30 \(bQuiet), slot 1 +9 EQ \(boosted)")
        XCTAssertGreaterThan(one, -80)
        XCTAssertNotEqual(both, one, accuracy: 0.5)
        XCTAssertEqual(bQuiet, one, accuracy: 1.5)
        XCTAssertGreaterThan(boosted - one, 6)
    }

    func testIRBlendAlignsAndInverts() {
        // The same decaying IR twice, the second with 1 ms of silence in front (a different pack).
        let ir = (0..<1500).map { Float(exp(-Double($0) / 200) * sin(Double($0) * 0.3)) }
        let a = UUID(), b = UUID()
        ImpulseStore.shared.set(a, .init(samples: ir, sampleRate: 48000))
        ImpulseStore.shared.set(b, .init(samples: [Float](repeating: 0, count: 48) + ir, sampleRate: 48000))
        func energy(_ x: [Float]?) -> Double { (x ?? []).reduce(0) { $0 + Double($1 * $1) } }
        let one = energy(ImpulseStore.shared.blend([.init(id: a)], sampleRate: 48000, maxLength: 8192))
        let aligned = energy(ImpulseStore.shared.blend([.init(id: a), .init(id: b)], align: true, sampleRate: 48000, maxLength: 8192))
        let inverted = energy(ImpulseStore.shared.blend([.init(id: a), .init(id: b, invert: true)], align: true, sampleRate: 48000, maxLength: 8192))
        print("IR blend energy: one \(one), aligned pair \(aligned), aligned + inverted \(inverted)")
        XCTAssertEqual(aligned / one, 4, accuracy: 0.2)      // in phase: +6 dB
        XCTAssertLessThan(inverted / one, 0.01)              // flipped: cancels
    }

    func testTonePresetWithoutIRSlotsStillDecodes() throws {
        var p = TonePreset.studioClean
        p.setIR(1, UUID())
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(TonePreset.self, from: data), p)
        var old = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(TonePreset.studioClean)) as! [String: Any]
        old.removeValue(forKey: "irSlots")
        let decoded = try JSONDecoder().decode(TonePreset.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(decoded.ir(0))
    }

    func testReverbDecayMatchesSetting() {
        for (model, decay) in [(1, 2.2), (3, 3.4), (4, 1.9)] {
            let r = FDNReverb(sampleRate: sr)
            r.configure(model: model, values: SIMD8<Float>(Float(decay), 0, 100, 5, 0, 0, 0, 0))
            var e: [Double] = []
            var block = 0.0
            for i in 0..<Int(sr * 4) {
                var l: Float = 0, rr: Float = 0
                r.process(i < 64 ? 1 : 0, &l, &rr)
                block += Double(l * l + rr * rr)
                if i % 4800 == 4799 { e.append(10 * log10(block + 1e-30)); block = 0 }
            }
            // Slope between 0.3 s and 1.5 s, extrapolated to −60 dB.
            let slope = (e[15] - e[3]) / 1.2
            let t60 = -60 / slope
            print("reverb model \(model): set \(decay) s, measured T60 \(String(format: "%.2f", t60)) s")
            XCTAssertLessThan(abs(t60 - decay) / decay, 0.45)
        }
    }

    func testPresetsAndAmpsRenderCleanly() throws {
        let di = performance()
        var presets = TonePreset.factory
        // Every amp, with its matching cab, dry.
        let pairs = [("blackpanel", "212alnico"), ("plexi", "412green"), ("uber", "412brit30"), ("red51", "412brit30"), ("rectified", "412rect")]
        for (amp, cab) in pairs {
            var p = TonePreset.hardRockLead
            p.name = amp
            p[.amp] = ToneBlock(modelID: amp)
            p[.cab] = ToneBlock(modelID: cab)
            p[.drive] = ToneBlock(enabled: false, modelID: "greenmid")
            p[.delay] = ToneBlock(enabled: false, modelID: "digital")
            p[.reverb] = ToneBlock(enabled: false, modelID: "hall")
            presets.append(p)
        }
        let dir = ProcessInfo.processInfo.environment["GUITARTAB_RENDER_DIR"]
        for p in presets {
            let chain = ToneChain(sampleRate: sr)
            chain.update(p)
            let start = Date()
            let (l, r) = chain.render(di)
            let cpu = Date().timeIntervalSince(start) / (Double(di.count) / sr)
            let peak = max(l.map(abs).max() ?? 0, r.map(abs).max() ?? 0)
            let rms = rmsDB(l)
            print(String(format: "%-18@ rms %6.1f dBFS  peak %5.2f  cpu %4.1f%% of real time", p.name as NSString, rms, peak, cpu * 100))
            XCTAssertFalse(l.contains { !$0.isFinite } || r.contains { !$0.isFinite }, p.name)
            XCTAssertLessThanOrEqual(peak, 1.0, p.name)
            XCTAssertGreaterThan(rms, -32, p.name)
            XCTAssertLessThan(rms, -10, p.name)
            if let dir {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(p.name.replacingOccurrences(of: " ", with: "-") + ".wav")
                try Self.wavStereo(l, r, sampleRate: sr).write(to: url)
            }
        }
        if let dir {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("0-clean-DI.wav")
            try Self.wavStereo(di, di, sampleRate: sr).write(to: url)
        }
    }

    /// Distortion goes where it should: the clean amp stays clean at its default settings,
    /// the high-gain amps saturate.
    func testCleanAmpIsCleanAndLeadAmpsSaturate() {
        func thd(amp: String) -> Double {
            var p = TonePreset.studioClean
            p[.amp] = ToneBlock(modelID: amp)
            p[.comp] = ToneBlock(enabled: false, modelID: "optical")
            p[.delay] = ToneBlock(enabled: false, modelID: "digital")
            p[.reverb] = ToneBlock(enabled: false, modelID: "spring")
            let chain = ToneChain(sampleRate: sr)
            chain.update(p)
            // Bypass the cab by measuring before it isn't possible here, so use a low note
            // whose harmonics sit in the cab's passband, and compare harmonic energy.
            let f = 220.0
            let x = (0..<Int(sr)).map { Float(0.15 * sin(2 * .pi * f * Double($0) / sr)) }
            let (y, _) = chain.render(x)
            let seg = Array(y[24000..<48000])
            func power(_ h: Double) -> Double {
                var re = 0.0, im = 0.0
                for (n, v) in seg.enumerated() { re += Double(v) * cos(2 * .pi * h * f * Double(n) / sr); im += Double(v) * sin(2 * .pi * h * f * Double(n) / sr) }
                return re * re + im * im
            }
            let fund = power(1)
            let harm = (2...8).map { power(Double($0)) }.reduce(0, +)
            return sqrt(harm / fund)
        }
        let clean = thd(amp: "blackpanel"), lead = thd(amp: "uber"), red = thd(amp: "red51")
        print(String(format: "THD: clean %.3f, über %.3f, red-channel %.3f", clean, lead, red))
        XCTAssertLessThan(clean, 0.08)
        XCTAssertGreaterThan(lead, 0.3)
        XCTAssertGreaterThan(red, 0.3)
    }

    static func wavStereo(_ l: [Float], _ r: [Float], sampleRate: Double) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(l.count * 4)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(2)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 4); u16(4); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        for i in l.indices {
            for v in [l[i], r[i]] { u16(UInt16(bitPattern: Int16(max(-1, min(1, v)) * 32767))) }
        }
        return d
    }
}
