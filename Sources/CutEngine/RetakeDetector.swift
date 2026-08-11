import Foundation

/// A run of consecutive sentences that are takes of the same line.
public struct RetakeGroup: Identifiable, Equatable, Sendable {
    public let id: Int
    /// Sentence ids in delivery order; the last is usually the keeper.
    public let sentenceIDs: [Int]

    public init(id: Int, sentenceIDs: [Int]) {
        self.id = id
        self.sentenceIDs = sentenceIDs
    }
}

/// Finds retakes: adjacent sentences whose word content is nearly identical.
/// Talking-head workflows repeat a line until it lands, so consecutive
/// high-similarity sentences are takes of the same line and only one should
/// survive the edit.
public enum RetakeDetector {
    /// Groups adjacent similar sentences; only groups of two or more takes
    /// are reported.
    public static func groups(
        in sentences: [TranscriptSentence],
        minSimilarity: Double = 0.6
    ) -> [RetakeGroup] {
        var result: [RetakeGroup] = []
        var current: [Int] = []

        func flush() {
            if current.count >= 2 {
                result.append(RetakeGroup(id: result.count, sentenceIDs: current))
            }
            current = []
        }

        let byID = Dictionary(uniqueKeysWithValues: sentences.map { ($0.id, $0) })
        for index in sentences.indices {
            if current.isEmpty {
                current = [sentences[index].id]
                continue
            }
            let candidate = sentences[index]
            // Compare against every take already in the group — successive
            // takes drift (abandoned prefixes, partial restarts), so the best
            // match may be an earlier take, not the immediately previous one.
            let best = current
                .compactMap { byID[$0] }
                .map { similarity($0.text, candidate.text) }
                .max() ?? 0
            if best >= minSimilarity {
                current.append(candidate.id)
            } else {
                flush()
                current = [candidate.id]
            }
        }
        flush()
        return result
    }

    /// Token-overlap coefficient: |A ∩ B| / min(|A|, |B|) over lowercased
    /// alphanumeric tokens. Robust to a flubbed word or two and to one take
    /// being an abandoned prefix of the other. Sentences under three tokens
    /// never match (too little signal).
    public static func similarity(_ a: String, _ b: String) -> Double {
        let tokensA = tokens(a)
        let tokensB = tokens(b)
        guard tokensA.count >= 3, tokensB.count >= 3 else { return 0 }
        let overlap = tokensA.intersection(tokensB).count
        return Double(overlap) / Double(min(tokensA.count, tokensB.count))
    }

    private static func tokens(_ text: String) -> Set<String> {
        Set(
            text.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
        )
    }
}
