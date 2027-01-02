import Foundation
import Testing
@testable import SegueKit

/// Example tracks and the answers segue gives for them, copied from its
/// spec/fixtures. Change the rules there first, then copy the file again.
private struct PlayingRules: Decodable {
    struct Marks: Decodable {
        var cue_in: Double?
        var segue: Double?
        var cue_out: Double?
        var gap: Double?
        var resume: Double?
    }

    struct Track: Decodable, CustomTestStringConvertible {
        struct Answers: Decodable {
            var start, finish, length, handover, handover_without_overlap, fade_in, fade_out: Double
            var cut, fades_out: Bool
        }

        var name: String
        var length, overlap, position: Double
        var marks: Marks
        var expect: Answers
        var testDescription: String { name }
    }

    struct Level: Decodable, CustomTestStringConvertible {
        struct Answers: Decodable { var gain: Double }

        var name: String
        var lufs, peak, target: Double
        var expect: Answers
        var testDescription: String { name }
    }

    var cues: [Track]
    var loudness: [Level]

    static let shared: PlayingRules = {
        let file = Bundle.module.url(forResource: "playing-rules", withExtension: "json")!
        return try! JSONDecoder().decode(PlayingRules.self, from: Data(contentsOf: file))
    }()
}

private func same(_ one: Double, _ other: Double) -> Bool { abs(one - other) < 1e-9 }

@Suite struct CuesTests {
    @Test(arguments: PlayingRules.shared.cues)
    fileprivate func agreesWithSegue(track: PlayingRules.Track) {
        let cues = Cues(length: track.length, cueIn: track.marks.cue_in, next: track.marks.segue, cueOut: track.marks.cue_out,
                        gapStart: track.marks.gap, resume: track.marks.resume)
        let expected = track.expect
        #expect(same(cues.start, expected.start))
        #expect(same(cues.finish, expected.finish))
        #expect(same(cues.length, expected.length))
        #expect(same(cues.handover(overlap: track.overlap), expected.handover))
        #expect(same(cues.handover(overlap: 0), expected.handover_without_overlap))
        #expect(cues.isCut == expected.cut)
        #expect(cues.fadesOut == expected.fades_out)
        let fades = cues.fades(at: track.position)
        #expect(same(fades.fadeIn, expected.fade_in))
        #expect(same(fades.fadeOut, expected.fade_out))
    }

    @Test func overlapsByAsMuchAsSegue() {
        #expect(PlayingRules.shared.cues.allSatisfy { $0.overlap == Cues.crossfade })
    }

    @Test func playsNeitherTheSilenceNorWhatTheCuesLeaveOut() {
        let cues = Cues(length: 200, cueIn: 5, cueOut: 190, gapStart: 60, resume: 160)
        #expect([0, 5, 60, 159, 160, 195].map { cues.plays(at: $0) } == [false, true, false, false, true, false])
    }

    /// Not one of segue's, which leaves this to mpv.
    @Test func neverPlaysPastTheEndOfTheFile() {
        #expect(Cues(length: 180.2, next: 181, cueOut: 181).finish == 180.2)
    }
}

@Suite struct LoudnessTests {
    @Test(arguments: PlayingRules.shared.loudness)
    fileprivate func agreesWithSegue(level: PlayingRules.Level) {
        #expect(same(Loudness(lufs: level.lufs, peak: level.peak).gain(target: level.target), level.expect.gain))
    }
}
