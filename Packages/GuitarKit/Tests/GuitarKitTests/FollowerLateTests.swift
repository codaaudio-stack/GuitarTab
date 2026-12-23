import XCTest
@testable import GuitarKit

final class FollowerLateTests: XCTestCase {
    private func frame(_ notes: [(Int, Float)], level: Float) -> PolyphonicFrame {
        PolyphonicFrame(notes: notes.map { DetectedNote(midi: $0.0, frequency: 440 * pow(2, Double($0.0 - 69) / 12), strength: $0.1) }, level: level, onset: 0)
    }

    /// 3-2-0-0-3-2 (Gmaj7): the high E's F♯4 is a twelfth above the A string's B2 and rings
    /// on after it; the A4 a twelfth above the D string fades with it. Settled: G B D F♯.
    func testRingingTwelfthIsPlayedFadingOneIsOvertone() {
        let attackNotes: [(Int, Float)] = [(43, 0.4), (47, 0.3), (50, 0.3), (55, 1), (59, 0.4), (62, 0.9), (66, 0.35), (69, 0.35)]
        let lateNotes: [(Int, Float)] = [(43, 0.1), (47, 0.1), (50, 0.15), (55, 0.5), (59, 0.25), (62, 1), (66, 0.3), (69, 0.03)]
        var track: [(Double, PolyphonicFrame)] = []
        for i in 0..<10 { track.append((Double(i) * 0.01, frame(attackNotes, level: 0.1))) }
        for i in 0..<10 { track.append((0.5 + Double(i) * 0.01, frame(lateNotes, level: 0.1))) }
        let notes = ChordFollower.lateNotes(track, named: [43, 47, 50, 55, 59, 62, 69], root: PitchClass(7), announced: 0.05, lateTime: 0.6, outlast: 1.3)
        XCTAssertEqual(notes.map { Set($0.map { PitchClass($0) }) }, Set([7, 11, 2, 6].map { PitchClass($0) }))
    }

    /// A root heard only faintly at the attack isn't built on.
    func testFaintRootIsNotBuiltOn() {
        let notes: [(Int, Float)] = [(50, 1), (55, 0.8), (59, 0.9), (64, 0.2), (66, 0.3)]
        let track = (0..<20).map { (Double($0) * 0.04, frame(notes, level: 0.1)) }
        XCTAssertNil(ChordFollower.lateNotes(track, named: [50, 55, 59, 64], root: PitchClass(4), announced: 0.05, lateTime: 0.6, outlast: 1.3))
    }
}
