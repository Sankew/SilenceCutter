import Testing
@testable import CutEngine

@Suite struct SentenceGrouperTests {
    /// Helper: build words 10 frames long, back to back at 25fps unless a
    /// custom start is given.
    func word(_ id: Int, _ text: String, start: Int? = nil) -> TranscriptWord {
        let startFrame = start ?? id * 10
        return TranscriptWord(
            id: id, text: text, startFrame: startFrame, endFrame: startFrame + 10
        )
    }

    @Test func splitsOnTerminalPunctuation() {
        let words = [
            word(0, "Hello"), word(1, "world."),
            word(2, "Next"), word(3, "sentence?"),
            word(4, "Third"),
        ]
        let sentences = SentenceGrouper.sentences(from: words, frameRate: .fps25)
        #expect(sentences.map(\.text) == ["Hello world.", "Next sentence?", "Third"])
    }

    @Test func splitsOnLongGap() {
        // Second take starts 2 seconds (50 frames at 25fps) after the first
        // trails off without punctuation.
        let words = [
            word(0, "But"), word(1, "it's"), word(2, "not"),
            word(3, "But", start: 30 + 50), word(4, "it's", start: 90),
        ]
        let sentences = SentenceGrouper.sentences(from: words, frameRate: .fps25)
        #expect(sentences.count == 2)
        #expect(sentences[0].text == "But it's not")
    }

    @Test func capsRunOnSentences() {
        let words = (0..<95).map { word($0, "word\($0)") }
        let sentences = SentenceGrouper.sentences(
            from: words, frameRate: .fps25, maxWords: 40
        )
        #expect(sentences.count == 3)
        #expect(sentences[0].words.count == 40)
    }

    @Test func punctuationInsideQuotesTerminates() {
        #expect(SentenceGrouper.endsSentence(#"done.""#))
        #expect(SentenceGrouper.endsSentence("done…"))
        #expect(!SentenceGrouper.endsSentence("mid,"))
        #expect(!SentenceGrouper.endsSentence("plain"))
    }

    @Test func sentenceSpansItsWords() {
        let words = [word(0, "One"), word(1, "two.")]
        let sentences = SentenceGrouper.sentences(from: words, frameRate: .fps25)
        #expect(sentences[0].startFrame == 0)
        #expect(sentences[0].endFrame == 20)
    }
}
