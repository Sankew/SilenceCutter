import Testing
@testable import CutEngine

@Suite struct SilenceDetectorTests {
    /// Window-level classification, independent of any media file.
    @Test func windowLevelsToSilences() {
        // 10 windows of 250ms: loud, loud, quiet x3, loud x2, quiet x3 (to end).
        // 0.25 is exactly representable in binary so expectations are exact.
        let levels: [Float] = [-20, -18, -50, -52, -48, -22, -19, -60, -55, -58]
        let silences = SilenceDetector.silences(
            fromWindowLevels: levels, windowDuration: 0.25, thresholdDB: -35
        )
        #expect(silences == [
            .init(start: 0.5, end: 1.25),
            .init(start: 1.75, end: 2.5),
        ])
    }

    @Test func allLoudYieldsNoSilences() {
        let silences = SilenceDetector.silences(
            fromWindowLevels: [-10, -12, -8], windowDuration: 0.02, thresholdDB: -35
        )
        #expect(silences.isEmpty)
    }

    @Test func allQuietYieldsOneFullSilence() {
        let silences = SilenceDetector.silences(
            fromWindowLevels: [Float](repeating: -60, count: 50),
            windowDuration: 0.02, thresholdDB: -35
        )
        #expect(silences == [.init(start: 0, end: 1.0)])
    }

    @Test func thresholdBoundaryIsExclusive() {
        // A window exactly at the threshold is NOT silence (level < threshold).
        let silences = SilenceDetector.silences(
            fromWindowLevels: [-35, -35.01], windowDuration: 1, thresholdDB: -35
        )
        #expect(silences == [.init(start: 1, end: 2)])
    }
}
