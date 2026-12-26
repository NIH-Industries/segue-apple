import Foundation

/// How loud a listen found a track, and how far to turn it up or down so it
/// sounds as loud as the rest - a port of segue's loudness.rb.
public struct Loudness: Equatable, Sendable {
    public static let target = -16.0
    static let headroom = 1.0
    static let maxBoost = 12.0

    public var lufs: Double
    public var peak: Double

    public init(lufs: Double, peak: Double) {
        self.lufs = lufs
        self.peak = peak
    }

    /// In dB. A quiet track is only turned up as far as its peak allows, so it never clips.
    public func gain(target: Double = Loudness.target) -> Double {
        var gain = target - lufs
        if gain > 0 { gain = min(gain, max(-peak - Loudness.headroom, 0), Loudness.maxBoost) }
        return (gain * 10).rounded() / 10
    }
}
