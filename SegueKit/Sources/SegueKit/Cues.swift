import Foundation

/// Where a track starts and stops, and when the next one takes over - a port
/// of segue's cues.rb and the rules in transitions.rb. Every mark is optional.
public struct Cues: Equatable, Sendable {
    /// A start-next mark this close to the end means the next track starts as
    /// this one stops.
    static let cutWithin = 1.0
    public static let crossfade = 5.0
    /// After a track that fades out by itself the next comes in at full level -
    /// this is only long enough not to click.
    static let segueFadeIn = 0.3
    static let minTail = 1.0

    public var fileLength: Double
    public var cueIn: Double?
    public var next: Double?
    public var cueOut: Double?
    /// The long silence a hidden track hides behind, from one mark to the other.
    public var gapStart: Double?
    public var resume: Double?

    public init(length: Double, cueIn: Double? = nil, next: Double? = nil, cueOut: Double? = nil,
                gapStart: Double? = nil, resume: Double? = nil) {
        fileLength = length
        self.cueIn = cueIn
        self.next = next
        self.cueOut = cueOut
        self.gapStart = gapStart
        self.resume = resume
    }

    public var start: Double { min(max(cueIn ?? 0, 0), fileLength) }
    /// Never past the end of the file, whatever the mark says.
    public var finish: Double { max(min(cueOut ?? fileLength, fileLength), start) }
    /// How long it plays for, less any silence skipped on the way.
    public var length: Double { finish - start - (gap.map { $0.upperBound - $0.lowerBound } ?? 0) }

    /// The silence to skip, or nil when its marks don't make sense together.
    public var gap: Range<Double>? {
        guard let gapStart, let resume, gapStart >= start, gapStart < resume, resume < finish else { return nil }
        return gapStart..<resume
    }

    /// Whether any of it is heard, at this point in the file.
    public func plays(at position: Double) -> Bool {
        position >= start && position <= finish && gap?.contains(position) != true
    }

    public func handover(overlap: Double = Cues.crossfade) -> Double {
        if overlap == 0 { return finish }
        return min(max(next ?? (finish - overlap), start), finish)
    }

    /// Whether the next track cuts in as this one stops, with nothing to fade over.
    public var isCut: Bool { next.map { $0 >= finish - Cues.cutWithin } ?? false }

    /// Whether the track fades out by itself, so the next can come straight in.
    public var fadesOut: Bool { next.map { !isCut && $0 < finish } ?? false }

    public struct Fades: Equatable, Sendable {
        public var fadeIn: Double
        public var fadeOut: Double
    }

    public func fades(at position: Double) -> Fades {
        guard fadesOut else { return Fades(fadeIn: Cues.crossfade, fadeOut: Cues.crossfade) }
        return Fades(fadeIn: Cues.segueFadeIn, fadeOut: max(finish - position, Cues.minTail))
    }
}
