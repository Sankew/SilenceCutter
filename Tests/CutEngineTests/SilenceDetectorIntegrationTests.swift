import AVFoundation
import Testing
@testable import CutEngine

/// End-to-end detector tests against real (synthesized) media files.
@Suite struct SilenceDetectorIntegrationTests {
    /// Regression test for the big-endian PCM bug: Sony XAVC S (and AIFF)
    /// store big-endian samples, and AVAssetReader preserves source endianness
    /// unless the output settings pin it. AIFF is big-endian by definition,
    /// so this catches any future regression without needing camera footage.
    @Test func detectsSilenceInBigEndianAIFF() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cutengine-tone-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: url) }

        let sampleRate = 48_000.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: true,
            AVLinearPCMIsFloatKey: false,
        ]

        // 0.5s of -9 dB sine, 1.0s of digital silence, 0.5s of sine.
        do {
            let file = try AVAudioFile(
                forWriting: url, settings: settings,
                commonFormat: .pcmFormatFloat32, interleaved: false
            )
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                channels: 1, interleaved: false
            )!
            let totalFrames = AVAudioFrameCount(sampleRate * 2.0)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames)!
            buffer.frameLength = totalFrames
            let samples = buffer.floatChannelData![0]
            for frame in 0..<Int(totalFrames) {
                let t = Double(frame) / sampleRate
                let inTone = t < 0.5 || t >= 1.5
                samples[frame] = inTone
                    ? Float(0.5 * sin(2 * .pi * 440 * t))
                    : 0
            }
            try file.write(from: buffer)
        } // file closes when it goes out of scope

        let detector = SilenceDetector(parameters: .init(thresholdDB: -40))
        let silences = try await detector.detectSilences(in: url)

        // Exactly one silence, covering the middle second (within a window
        // or two of slack at each edge).
        #expect(silences.count == 1)
        let silence = try #require(silences.first)
        #expect(abs(silence.start - 0.5) < 0.05)
        #expect(abs(silence.end - 1.5) < 0.05)

        // And the level stats must be sane — the byte-swap bug produced
        // inf/nan levels, so guard against that class of corruption directly.
        let levels = try await detector.windowLevels(in: url)
        #expect(levels.allSatisfy { $0.isFinite })
        let stats = AudioLevelStats(windowLevels: levels)
        // The tone RMS is about -9 dBFS (0.5 amplitude sine: 0.5/sqrt(2)).
        #expect(abs(stats.percentile(95) - -9) < 3)
    }
}
