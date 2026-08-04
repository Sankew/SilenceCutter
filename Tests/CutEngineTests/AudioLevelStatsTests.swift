import Testing
@testable import CutEngine

@Suite struct AudioLevelStatsTests {
    @Test func percentilesOnKnownDistribution() {
        let stats = AudioLevelStats(windowLevels: [-60, -50, -40, -30, -20])
        #expect(stats.percentile(0) == -60)
        #expect(stats.percentile(50) == -40)
        #expect(stats.percentile(100) == -20)
        #expect(stats.percentile(25) == -50)
    }

    @Test func bimodalSpeechRecordingSuggestsUsableThreshold() {
        // 40% pause windows near -55 dB, 60% speech windows near -20 dB.
        let levels = [Float](repeating: -55, count: 400) + [Float](repeating: -20, count: 600)
        let stats = AudioLevelStats(windowLevels: levels)
        let threshold = stats.suggestedThresholdDB
        // Must sit between floor and speech, closer to the floor.
        #expect(threshold > -55)
        #expect(threshold < -30)
    }

    @Test func hotNoiseFloorStaysBelowMidpoint() {
        // High-gain setup: floor -38, speech -12. Floor+8 = -30 would eat
        // quiet speech? midpoint = -25; rule takes min(-30, -25) = -30.
        let levels = [Float](repeating: -38, count: 300) + [Float](repeating: -12, count: 700)
        let stats = AudioLevelStats(windowLevels: levels)
        #expect(stats.suggestedThresholdDB == -30)
    }

    @Test func flatSignalFallsBackToDefault() {
        let stats = AudioLevelStats(windowLevels: [Float](repeating: -40, count: 100))
        #expect(stats.suggestedThresholdDB == -35)
    }

    @Test func emptyLevelsAreSafe() {
        let stats = AudioLevelStats(windowLevels: [])
        #expect(stats.percentile(50) == -160)
        #expect(stats.suggestedThresholdDB == -35)
    }
}
