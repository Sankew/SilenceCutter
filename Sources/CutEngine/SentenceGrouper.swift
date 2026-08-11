import Foundation

/// A sentence-level grouping of transcript words — the natural unit for
/// text-based editing decisions (you keep or cut a spoken line, not a word).
public struct TranscriptSentence: Identifiable, Equatable, Sendable {
    public let id: Int
    public let words: [TranscriptWord]

    public init(id: Int, words: [TranscriptWord]) {
        self.id = id
        self.words = words
    }

    public var text: String {
        words.map(\.text).joined(separator: " ")
    }

    public var startFrame: Int { words.first?.startFrame ?? 0 }
    public var endFrame: Int { words.last?.endFrame ?? 0 }

    public func frameRange() -> Range<Int> {
        startFrame..<max(endFrame, startFrame + 1)
    }
}

public enum SentenceGrouper {
    /// Groups words into sentences on three signals:
    /// - terminal punctuation (. ? ! …) at the end of a word,
    /// - a pause between words longer than `gapThreshold` (a new take or a
    ///   new thought usually follows a beat of silence),
    /// - a hard cap so a punctuation-free ramble still breaks into rows.
    public static func sentences(
        from words: [TranscriptWord],
        frameRate: FrameRate,
        gapThreshold: Double = 0.8,
        maxWords: Int = 40
    ) -> [TranscriptSentence] {
        var result: [TranscriptSentence] = []
        var current: [TranscriptWord] = []

        func flush() {
            guard !current.isEmpty else { return }
            result.append(TranscriptSentence(id: result.count, words: current))
            current = []
        }

        for (index, word) in words.enumerated() {
            current.append(word)

            if endsSentence(word.text) || current.count >= maxWords {
                flush()
                continue
            }
            if index + 1 < words.count {
                let gap = frameRate.seconds(
                    forFrames: words[index + 1].startFrame - word.endFrame
                )
                if gap > gapThreshold {
                    flush()
                }
            }
        }
        flush()
        return result
    }

    static func endsSentence(_ text: String) -> Bool {
        // Ignore trailing quotes/brackets when looking for the terminator.
        let trimmed = text.trimmingCharacters(
            in: CharacterSet(charactersIn: "\"')]}”’")
        )
        guard let last = trimmed.last else { return false }
        return ".?!…".contains(last)
    }
}
