import Testing
@testable import CutEngine

@Suite struct EditTimelineTests {
    // Kept: [100..200) and [400..500) -> edited timeline of 200 frames.
    let timeline = EditTimeline(segments: [
        .init(startFrame: 100, frameCount: 100),
        .init(startFrame: 400, frameCount: 100),
    ])

    @Test func sourceToEditedInsideSegments() {
        #expect(timeline.editedFrame(forSourceFrame: 100) == 0)
        #expect(timeline.editedFrame(forSourceFrame: 150) == 50)
        #expect(timeline.editedFrame(forSourceFrame: 400) == 100)
        #expect(timeline.editedFrame(forSourceFrame: 499) == 199)
    }

    @Test func sourceInsideCutSnapsToNextKept() {
        #expect(timeline.editedFrame(forSourceFrame: 0) == 0)
        #expect(timeline.editedFrame(forSourceFrame: 250) == 100)
        #expect(timeline.editedFrame(forSourceFrame: 900) == 200)
    }

    @Test func editedToSourceRoundTrips() {
        #expect(timeline.sourceFrame(forEditedFrame: 0) == 100)
        #expect(timeline.sourceFrame(forEditedFrame: 99) == 199)
        #expect(timeline.sourceFrame(forEditedFrame: 100) == 400)
        #expect(timeline.sourceFrame(forEditedFrame: 199) == 499)
        // Past the end clamps to the last kept frame.
        #expect(timeline.sourceFrame(forEditedFrame: 5000) == 499)
    }

    @Test func emptyTimelineIsSafe() {
        let empty = EditTimeline(segments: [])
        #expect(empty.totalFrames == 0)
        #expect(empty.editedFrame(forSourceFrame: 50) == 0)
        #expect(empty.sourceFrame(forEditedFrame: 50) == 0)
    }
}

@Suite struct RetakeDetectorTests {
    func sentence(_ id: Int, _ text: String) -> TranscriptSentence {
        let words = text.split(separator: " ").enumerated().map { index, token in
            TranscriptWord(
                id: id * 100 + index, text: String(token),
                startFrame: id * 1000 + index * 10,
                endFrame: id * 1000 + index * 10 + 10
            )
        }
        return TranscriptSentence(id: id, words: words)
    }

    @Test func groupsConsecutiveRetakes() {
        // The real pattern from the user's C5683 clip: same line, four tries.
        let sentences = [
            sentence(0, "But it's not just that Apple has added some improvements."),
            sentence(1, "But it's not just that Apple has added some significant improvements."),
            sentence(2, "Apple has added some significant improvements and got around dropping."),
            sentence(3, "But it's not just that Apple has added significant improvements."),
            sentence(4, "Totally different closing line about the weather."),
        ]
        let groups = RetakeDetector.groups(in: sentences)
        #expect(groups.count == 1)
        #expect(groups[0].sentenceIDs == [0, 1, 2, 3])
    }

    @Test func distinctSentencesDoNotGroup() {
        let sentences = [
            sentence(0, "Welcome back to the channel everyone."),
            sentence(1, "Today we are looking at the new update."),
            sentence(2, "Let's dive right into the details now."),
        ]
        #expect(RetakeDetector.groups(in: sentences).isEmpty)
    }

    @Test func shortSentencesNeverMatch() {
        #expect(RetakeDetector.similarity("So.", "So.") == 0)
        let sentences = [sentence(0, "Okay so."), sentence(1, "Okay so.")]
        #expect(RetakeDetector.groups(in: sentences).isEmpty)
    }

    @Test func multipleGroupsAreSeparated() {
        let sentences = [
            sentence(0, "First line about the camera sensor quality."),
            sentence(1, "First line about the camera sensor quality here."),
            sentence(2, "Now something entirely different in the middle."),
            sentence(3, "Closing thoughts on the battery life today."),
            sentence(4, "Closing thoughts on battery life again today."),
        ]
        let groups = RetakeDetector.groups(in: sentences)
        #expect(groups.count == 2)
        #expect(groups[0].sentenceIDs == [0, 1])
        #expect(groups[1].sentenceIDs == [3, 4])
    }
}
