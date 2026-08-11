import Foundation

/// Turns detected silences into the list of segments to keep, snapped to frames.
public struct CutListBuilder: Sendable {
    public struct Parameters: Sendable {
        /// Silences shorter than this are ignored (kept in the edit) — natural
        /// speech pauses shouldn't produce cuts.
        public var minSilenceDuration: Double
        /// Speech segments shorter than this (before padding) are dropped as noise.
        public var minSpeechDuration: Double
        /// Extra time kept before each speech segment so onsets aren't clipped.
        public var padBefore: Double
        /// Extra time kept after each speech segment so tails aren't clipped.
        public var padAfter: Double

        public init(
            minSilenceDuration: Double = 0.6,
            minSpeechDuration: Double = 0.25,
            padBefore: Double = 0.15,
            padAfter: Double = 0.25
        ) {
            self.minSilenceDuration = minSilenceDuration
            self.minSpeechDuration = minSpeechDuration
            self.padBefore = padBefore
            self.padAfter = padAfter
        }

        /// Only removes long dead air; keeps natural pacing and breaths.
        public static let gentle = Parameters(
            minSilenceDuration: 1.2, minSpeechDuration: 0.3,
            padBefore: 0.3, padAfter: 0.4
        )
        /// Sensible middle ground for talking-head content.
        public static let balanced = Parameters(
            minSilenceDuration: 0.6, minSpeechDuration: 0.25,
            padBefore: 0.15, padAfter: 0.25
        )
        /// Jump-cut style: every pause goes, minimal padding.
        public static let aggressive = Parameters(
            minSilenceDuration: 0.35, minSpeechDuration: 0.2,
            padBefore: 0.06, padAfter: 0.12
        )
    }

    /// A segment of the source clip to keep, in exact frames.
    public struct Segment: Equatable, Sendable {
        public var startFrame: Int
        public var frameCount: Int

        public init(startFrame: Int, frameCount: Int) {
            self.startFrame = startFrame
            self.frameCount = frameCount
        }
    }

    public let parameters: Parameters

    public init(parameters: Parameters = Parameters()) {
        self.parameters = parameters
    }

    /// Builds frame-snapped keep segments for a clip.
    /// - Parameters:
    ///   - silences: detected silences, ordered, non-overlapping.
    ///   - clipDuration: full clip length in seconds.
    ///   - frameRate: the clip's exact frame rate.
    public func segments(
        silences: [SilenceDetector.Silence],
        clipDuration: Double,
        frameRate: FrameRate
    ) -> [Segment] {
        // 1. Only silences long enough to be worth cutting.
        let significant = silences.filter { $0.duration >= parameters.minSilenceDuration }

        // 2. Invert to speech ranges.
        var speech: [(start: Double, end: Double)] = []
        var cursor = 0.0
        for silence in significant {
            if silence.start > cursor {
                speech.append((cursor, silence.start))
            }
            cursor = silence.end
        }
        if cursor < clipDuration {
            speech.append((cursor, clipDuration))
        }

        // 3. Drop blips, then pad and clamp.
        let padded = speech
            .filter { $0.end - $0.start >= parameters.minSpeechDuration }
            .map { (
                start: max(0, $0.start - parameters.padBefore),
                end: min(clipDuration, $0.end + parameters.padAfter)
            ) }

        // 4. Merge ranges that padding made touch or overlap.
        var merged: [(start: Double, end: Double)] = []
        for range in padded {
            if var last = merged.last, range.start <= last.end {
                last.end = max(last.end, range.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(range)
            }
        }

        // 5. Snap outward to whole frames (floor start, ceil end) so no audible
        // content inside the range is lost, and clamp to the clip's frame count.
        let totalFrames = frameRate.frameFloor(seconds: clipDuration)
        return merged.compactMap { range in
            let startFrame = frameRate.frameFloor(seconds: range.start)
            let endFrame = min(frameRate.frameCeil(seconds: range.end), totalFrames)
            guard endFrame > startFrame else { return nil }
            return Segment(startFrame: startFrame, frameCount: endFrame - startFrame)
        }
    }

    /// Removes explicit frame ranges (e.g. text-selection cuts) from a segment
    /// list, splitting segments where a removal lands inside one. Removals may
    /// overlap each other and the segments arbitrarily.
    public static func subtracting(
        _ removals: [Range<Int>],
        from segments: [Segment]
    ) -> [Segment] {
        guard !removals.isEmpty else { return segments }
        let sorted = removals.sorted { $0.lowerBound < $1.lowerBound }
        var result: [Segment] = []
        for segment in segments {
            var pieces: [Range<Int>] = [
                segment.startFrame..<(segment.startFrame + segment.frameCount)
            ]
            for removal in sorted {
                pieces = pieces.flatMap { piece -> [Range<Int>] in
                    guard removal.overlaps(piece) else { return [piece] }
                    var kept: [Range<Int>] = []
                    if removal.lowerBound > piece.lowerBound {
                        kept.append(piece.lowerBound..<removal.lowerBound)
                    }
                    if removal.upperBound < piece.upperBound {
                        kept.append(removal.upperBound..<piece.upperBound)
                    }
                    return kept
                }
            }
            result.append(contentsOf: pieces.map {
                Segment(startFrame: $0.lowerBound, frameCount: $0.count)
            })
        }
        return result
    }
}
