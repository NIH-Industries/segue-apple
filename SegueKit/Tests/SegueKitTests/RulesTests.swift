import Testing
@testable import SegueKit

@Suite struct CuesTests {
    let marked = Cues(length: 200, cueIn: 2.5, next: 186, cueOut: 192)

    @Test func playsTheWholeFileWithNoMarks() {
        let cues = Cues(length: 200)
        #expect([cues.start, cues.finish, cues.length] == [0, 200, 200])
        #expect(cues.handover() == 195)
        #expect(cues.handover(overlap: 0) == 200)
        #expect(!cues.isCut && !cues.fadesOut)
    }

    @Test func playsFromCueInToCueOut() {
        #expect([marked.start, marked.finish, marked.length] == [2.5, 192, 189.5])
        #expect(marked.handover() == 186)
        #expect(marked.handover(overlap: 0) == 192)
    }

    @Test func keepsTheHandoverInsideThePartThatPlays() {
        #expect(Cues(length: 200, next: 180, cueOut: 150).handover() == 150)
    }

    @Test func neverPlaysPastTheEndOfTheFile() {
        #expect(Cues(length: 180.2, next: 181, cueOut: 181).finish == 180.2)
    }

    @Test func cutsWithinASecondOfTheEnd() {
        #expect(Cues(length: 200, next: 200).isCut)
        #expect(Cues(length: 200, next: 179.6, cueOut: 180.4).isCut)
        #expect(!Cues(length: 200, next: 190).isCut)
    }

    @Test func comesStraightInOverATrackThatFadesOut() {
        #expect(marked.fades(at: 186) == Cues.Fades(fadeIn: 0.3, fadeOut: 6))
        #expect(marked.fades(at: 191.8) == Cues.Fades(fadeIn: 0.3, fadeOut: 1))
        #expect(Cues(length: 200).fades(at: 195) == Cues.Fades(fadeIn: 5, fadeOut: 5))
    }
}

@Suite struct LoudnessTests {
    @Test(arguments: [(-8.0, 0.0, -8.0), (-22, -9, 6), (-20, -2.5, 1.5), (-20, 0, 0), (-40, -30, 12)])
    func gain(lufs: Double, peak: Double, expected: Double) {
        #expect(Loudness(lufs: lufs, peak: peak).gain() == expected)
    }
}
