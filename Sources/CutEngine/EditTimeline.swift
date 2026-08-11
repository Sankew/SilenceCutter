import Foundation

/// Bidirectional mapping between source-clip frames and the edited timeline
/// formed by laying the kept segments back to back — the math behind playing
/// the edit and keeping the playhead in sync with the source waveform.
public struct EditTimeline: Equatable, Sendable {
    public let segments: [CutListBuilder.Segment]

    public init(segments: [CutListBuilder.Segment]) {
        self.segments = segments
    }

    public var totalFrames: Int {
        segments.reduce(0) { $0 + $1.frameCount }
    }

    /// Edited-timeline frame for a source frame. A source frame inside a cut
    /// maps to the start of the next kept segment (or the very end if there
    /// is none) — i.e. "the next thing you'd hear".
    public func editedFrame(forSourceFrame sourceFrame: Int) -> Int {
        var offset = 0
        for segment in segments {
            let end = segment.startFrame + segment.frameCount
            if sourceFrame < segment.startFrame {
                return offset
            }
            if sourceFrame < end {
                return offset + (sourceFrame - segment.startFrame)
            }
            offset += segment.frameCount
        }
        return offset
    }

    /// Source frame for an edited-timeline frame.
    public func sourceFrame(forEditedFrame editedFrame: Int) -> Int {
        var remaining = editedFrame
        for segment in segments {
            if remaining < segment.frameCount {
                return segment.startFrame + remaining
            }
            remaining -= segment.frameCount
        }
        // Past the end: clamp to the last kept frame.
        if let last = segments.last {
            return last.startFrame + last.frameCount - 1
        }
        return 0
    }
}
