import AVFoundation

/// One of the two players a crossfade runs between: a player node for the
/// fades, then an eq used only for its gain, which can turn a quiet track up
/// where a node's volume stops at full.
@MainActor
final class Deck {
    struct Unplayable: Error {}

    private let node = AVAudioPlayerNode()
    private var eq = AVAudioUnitEQ(numberOfBands: 1)
    private let engine: AVAudioEngine
    private let output: AVAudioNode
    private var file: AVAudioFile?
    private var format: AVAudioFormat?
    private var from = 0.0
    private var lastPosition = 0.0
    private var generation = 0

    /// The end of what was scheduled has been heard.
    private(set) var finished = false

    init(engine: AVAudioEngine, output: AVAudioNode) {
        self.engine = engine
        self.output = output
        engine.attach(node)
        engine.attach(eq)
    }

    var volume: Float {
        get { node.volume }
        set { node.volume = newValue }
    }

    /// Opens a file and gives back how long it really is, which a tag only
    /// knows to the second.
    func load(_ url: URL, gain: Double) throws -> Double {
        stop()
        let file = try AVAudioFile(forReading: url)
        guard (1...2).contains(file.processingFormat.channelCount) else { throw Unplayable() }
        if format != file.processingFormat {
            // An eq that has been used for one format won't take another while
            // audio is running, and says so with an exception swift can't
            // catch. A new one will, and the mixer after it takes anything.
            engine.disconnectNodeOutput(node)
            engine.detach(eq)
            eq = AVAudioUnitEQ(numberOfBands: 1)
            engine.attach(eq)
            // Joined to the mixer last, which is what brings the node to life.
            engine.connect(node, to: eq, format: file.processingFormat)
            engine.connect(eq, to: output, format: file.processingFormat)
            format = file.processingFormat
        }
        eq.globalGain = Float(gain)
        self.file = file
        return Double(file.length) / file.processingFormat.sampleRate
    }

    /// Plays part of the file, now or at a host time.
    func play(from: Double, to: Double, at hostTime: UInt64? = nil) {
        guard let file, engine.isRunning else { return }
        silence()
        self.from = from
        lastPosition = from
        let rate = file.processingFormat.sampleRate
        let first = AVAudioFramePosition(from * rate)
        let last = min(AVAudioFramePosition(to * rate), file.length)
        guard last > first else {
            finished = true
            return
        }
        let playing = generation
        node.scheduleSegment(file, startingFrame: first, frameCount: AVAudioFrameCount(last - first), at: nil,
                             completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == playing else { return }
                self.finished = true
            }
        }
        node.play(at: hostTime.map { AVAudioTime(hostTime: $0) })
    }

    /// Where playback has got to in the file. Before a start set for later has
    /// come round, that is short of where it will start.
    var position: Double {
        if let time = clock { lastPosition = time.position }
        return lastPosition
    }

    var hasStarted: Bool { clock.map { $0.position >= from } ?? false }

    /// The host time at which playback reaches a position.
    func hostTime(of position: Double) -> UInt64? {
        guard let clock, clock.host > 0 else { return nil }
        return clock.host + AVAudioTime.hostTime(forSeconds: max(position - clock.position, 0))
    }

    func stop() {
        silence()
        file = nil
    }

    /// Stops the sound, with the file left open to carry on from.
    func silence() {
        generation += 1
        finished = false
        node.stop()
    }

    private var clock: (position: Double, host: UInt64)? {
        guard engine.isRunning, node.isPlaying, let rendered = node.lastRenderTime,
              let time = node.playerTime(forNodeTime: rendered) else { return nil }
        return (from + Double(time.sampleTime) / time.sampleRate, rendered.isHostTimeValid ? rendered.hostTime : 0)
    }
}
