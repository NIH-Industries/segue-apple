import Foundation

/// The shape of a whole track, how loud it is from one end to the other - a port of segue's waveform.rb.
public struct Waveform: Equatable, Sendable {
    private static let floor = -60.0

    /// How long the track it was made from really is.
    public let seconds: Double
    private let amplitudes: [Double]

    /// Each byte is a level in decibels, from 0 for the quietest to 255 for full scale.
    public init?(seconds: Double, shape: Data) {
        guard seconds > 0, !shape.isEmpty else { return nil }
        self.seconds = seconds
        // Loudness falls away too slowly in decibels to look like much.
        amplitudes = shape.map { $0 == 0 ? 0 : pow(10, Waveform.floor * (1 - Double($0) / 255) / 20) }
    }

    /// How tall to draw each of so many columns, up to 1 for the loudest of them.
    public func heights(_ columns: Int) -> [Double] {
        guard columns > 0 else { return [] }
        let heights = (0..<columns).map { index in
            let from = index * amplitudes.count / columns
            let slice = amplitudes[from..<max((index + 1) * amplitudes.count / columns, from + 1)]
            return slice.reduce(0, +) / Double(slice.count)
        }
        let tallest = heights.max() ?? 0
        return tallest > 0 ? heights.map { $0 / tallest } : heights
    }
}
