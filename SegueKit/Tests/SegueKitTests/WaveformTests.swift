import Foundation
import Testing
@testable import SegueKit

@Suite struct WaveformTests {
    /// The answers are what segue's own gives for the same bytes.
    @Test func drawsTheSameShapeAsSegue() throws {
        let waveform = try #require(Waveform(seconds: 10, shape: Data([0, 128, 255, 191, 64, 0, 230, 90])))
        let segue: [(Int, [Double])] = [(3, [0.04066772, 1.0, 0.4393783]),
                                    (8, [0.0, 0.03205401, 1.0, 0.1766277, 0.00566163, 0.0, 0.5080218, 0.01145048]),
                                    (11, [0.0, 0.0, 0.03205401, 1.0, 1.0, 0.1766277, 0.00566163, 0.0, 0.0, 0.5080218, 0.01145048])]
        for (columns, expected) in segue {
            let heights = waveform.heights(columns)
            #expect(heights.count == expected.count)
            #expect(zip(heights, expected).allSatisfy { abs($0 - $1) < 1e-6 })
        }
    }

    @Test func drawsSilenceAsNothing() throws {
        #expect(try #require(Waveform(seconds: 1, shape: Data([0, 0]))).heights(2) == [0, 0])
        #expect(Waveform(seconds: 0, shape: Data([1])) == nil)
        #expect(Waveform(seconds: 1, shape: Data()) == nil)
    }

    @Test func readsTheOnesPublished() throws {
        let library = try makeLibrary()
        let track = Track(id: 1, key: "a.mp3", title: "a", length: 9)
        #expect(try library.waveform(for: track) == nil)

        let url = try temporaryDirectory().appending(path: "waveforms.db")
        try makeDatabase(at: url, """
            CREATE TABLE waveforms (key TEXT PRIMARY KEY, seconds REAL NOT NULL, shape BLOB NOT NULL) WITHOUT ROWID;
            INSERT INTO waveforms VALUES ('a.mp3', 9.5, x'00ff');
            """)
        try library.open(waveforms: url)
        #expect(try library.waveform(for: track) == Waveform(seconds: 9.5, shape: Data([0, 255])))
        library.close()
        #expect(try library.waveform(for: track) == nil)
    }
}
