import Testing
@testable import CutEngine

@Suite struct CutListBuilderTests {
    typealias Silence = SilenceDetector.Silence

    let builder = CutListBuilder(parameters: .init(
        minSilenceDuration: 0.6,
        minSpeechDuration: 0.25,
        padBefore: 0.15,
        padAfter: 0.25
    ))

    @Test func noSilencesKeepsWholeClip() {
        let segments = builder.segments(silences: [], clipDuration: 10, frameRate: .fps25)
        #expect(segments == [.init(startFrame: 0, frameCount: 250)])
    }

    @Test func shortSilenceIsNotCut() {
        // 0.4s pause is below minSilenceDuration -> single segment.
        let segments = builder.segments(
            silences: [Silence(start: 5.0, end: 5.4)],
            clipDuration: 10, frameRate: .fps25
        )
        #expect(segments.count == 1)
        #expect(segments[0] == .init(startFrame: 0, frameCount: 250))
    }

    @Test func longSilenceSplitsClipWithPadding() {
        // Speech 0-4, silence 4-8, speech 8-10 at 25fps.
        let segments = builder.segments(
            silences: [Silence(start: 4, end: 8)],
            clipDuration: 10, frameRate: .fps25
        )
        // Keep 1: 0 to 4+0.25pad -> frames 0..<107 (4.25*25 = 106.25, ceil 107).
        // Keep 2: 8-0.15pad -> 7.85*25 = 196.25, floor 196 -> to end (250).
        #expect(segments == [
            .init(startFrame: 0, frameCount: 107),
            .init(startFrame: 196, frameCount: 54),
        ])
    }

    @Test func speechBlipBetweenSilencesIsDropped() {
        // 0.1s of noise between two long silences disappears entirely.
        let segments = builder.segments(
            silences: [Silence(start: 2, end: 5), Silence(start: 5.1, end: 9)],
            clipDuration: 10, frameRate: .fps25
        )
        #expect(segments.count == 2)
        #expect(segments[0].startFrame == 0)
        // Second kept segment starts near 9s, not near 5.1s.
        #expect(segments[1].startFrame >= 220)
    }

    @Test func paddingMergesCloseSegments() {
        // Silence 4.0-4.7 is above minSilence (0.7s) but padding (0.25 after +
        // 0.15 before = 0.4) shrinks the gap to 0.3s of actual cut. Segments
        // stay separate only if padded ranges don't touch; here they don't.
        // Now use silence 4.0-4.45: below minSilence, single segment.
        let separate = builder.segments(
            silences: [Silence(start: 4, end: 4.7)],
            clipDuration: 10, frameRate: .fps25
        )
        #expect(separate.count == 2)

        let mergedBuilder = CutListBuilder(parameters: .init(
            minSilenceDuration: 0.6, minSpeechDuration: 0.25,
            padBefore: 0.4, padAfter: 0.4
        ))
        let merged = mergedBuilder.segments(
            silences: [Silence(start: 4, end: 4.7)],
            clipDuration: 10, frameRate: .fps25
        )
        // Padding 0.4+0.4 = 0.8 > 0.7 silence -> ranges overlap -> one segment.
        #expect(merged == [.init(startFrame: 0, frameCount: 250)])
    }

    @Test func fractionalRateSnapsToExactFrames() {
        let rate = FrameRate.fps29_97
        let segments = builder.segments(
            silences: [Silence(start: 4, end: 8)],
            clipDuration: 60, frameRate: rate
        )
        // All boundaries must be whole frames — validated by construction of
        // Segment, but verify the rational strings are exact multiples.
        for segment in segments {
            let time = rate.rationalTime(forFrames: segment.startFrame)
            #expect(time.hasSuffix("/30000s") || time == "0s")
        }
    }

    @Test func subtractingSplitsSegmentsAroundRemovals() {
        let segments = [CutListBuilder.Segment(startFrame: 0, frameCount: 100)]
        // Removal in the middle splits into two.
        #expect(CutListBuilder.subtracting([40..<60], from: segments) == [
            .init(startFrame: 0, frameCount: 40),
            .init(startFrame: 60, frameCount: 40),
        ])
        // Removal covering the whole segment deletes it.
        #expect(CutListBuilder.subtracting([0..<100], from: segments).isEmpty)
        // Removal overlapping the leading edge trims it.
        #expect(CutListBuilder.subtracting([-10..<25], from: segments) == [
            .init(startFrame: 25, frameCount: 75),
        ])
        // Non-overlapping removal changes nothing.
        #expect(CutListBuilder.subtracting([200..<300], from: segments) == segments)
        // Overlapping removals compose.
        #expect(CutListBuilder.subtracting([10..<30, 20..<50], from: segments) == [
            .init(startFrame: 0, frameCount: 10),
            .init(startFrame: 50, frameCount: 50),
        ])
    }

    @Test func emptyClipYieldsNoSegments() {
        // Clip that is entirely one long silence.
        let segments = builder.segments(
            silences: [Silence(start: 0, end: 10)],
            clipDuration: 10, frameRate: .fps25
        )
        #expect(segments.isEmpty)
    }
}
