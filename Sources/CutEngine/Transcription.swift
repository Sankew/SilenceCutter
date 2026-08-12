import AVFoundation
import Foundation
import WhisperKit

/// A transcribed word with frame-exact timing in the source clip.
public struct TranscriptWord: Identifiable, Equatable, Sendable {
    public let id: Int
    public let text: String
    public let startFrame: Int
    public let endFrame: Int

    public init(id: Int, text: String, startFrame: Int, endFrame: Int) {
        self.id = id
        self.text = text
        self.startFrame = startFrame
        self.endFrame = endFrame
    }

    public func frameRange() -> Range<Int> {
        startFrame..<max(endFrame, startFrame + 1)
    }
}

/// On-device transcription via WhisperKit (open-source Whisper on CoreML).
/// Uses the best available large Whisper variant, running on the GPU, and
/// downloads weights automatically on first use into Application Support —
/// the app bundle stays small and no audio ever leaves the machine.
public struct TranscriptionEngine: Sendable {
    /// Best-first model preference, matched exactly (never by substring —
    /// "large-v3_turbo" is also a substring of the lower-accuracy
    /// distil-whisper builds).
    ///
    /// large-v3-turbo is OpenAI's distilled-decoder release of large-v3:
    /// large-v3 transcription quality at several times the decode speed, which
    /// makes it the best practical choice for full-quality on-device work.
    /// Plain large-v3 is the accuracy ceiling if turbo is unavailable, and the
    /// small/base English models are the fallbacks.
    public static let preferredModels = [
        "openai_whisper-large-v3-v20240930_turbo",
        "openai_whisper-large-v3_turbo",
        "openai_whisper-large-v3",
        "openai_whisper-small.en",
        "openai_whisper-base.en",
    ]

    public init() {}

    /// Picks the best model WhisperKit's repository offers, remembering the
    /// choice so later (possibly offline) runs use the same local weights.
    static func resolveModelName() async -> String {
        let defaults = UserDefaults.standard
        if let available = try? await WhisperKit.fetchAvailableModels() {
            for preferred in preferredModels where available.contains(preferred) {
                defaults.set(preferred, forKey: "transcription.modelName")
                return preferred
            }
        }
        return defaults.string(forKey: "transcription.modelName")
            ?? "openai_whisper-base.en"
    }

    /// Transcribes the clip's audio and returns words snapped to frames.
    public func transcribe(
        url: URL,
        frameRate: FrameRate,
        progress: (@Sendable (String) -> Void)? = nil
    ) async throws -> [TranscriptWord] {
        progress?("Preparing speech model (first run downloads ~1 GB)…")
        let model = await Self.resolveModelName()
        let config = WhisperKitConfig(
            model: model,
            computeOptions: ModelComputeOptions(
                audioEncoderCompute: .cpuAndGPU,
                textDecoderCompute: .cpuAndGPU
            )
        )
        let whisper = try await WhisperKit(config)

        progress?("Reading audio…")
        // Whisper expects 16 kHz mono float PCM; extract it ourselves with
        // the same audio-only AVAssetReader strategy as silence detection
        // (WhisperKit's own file loader doesn't handle video containers).
        let audio = try await Self.monoFloatAudio(url: url, sampleRate: 16_000)

        progress?("Transcribing…")
        let results = try await whisper.transcribe(
            audioArray: audio,
            decodeOptions: DecodingOptions(
                wordTimestamps: true,
                // Split long audio on voice activity rather than fixed 30s
                // windows: chunk edges land in silence instead of mid-word,
                // which removes most boundary hallucination and repetition
                // on long takes.
                chunkingStrategy: .vad
            )
        )

        var words: [TranscriptWord] = []
        for result in results {
            for segment in result.segments {
                for timing in segment.words ?? [] {
                    let text = timing.word.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    // Whisper marker tokens ([BLANK_AUDIO], [MUSIC], …) are
                    // not speech.
                    guard !(text.hasPrefix("[") && text.hasSuffix("]")) else { continue }
                    words.append(TranscriptWord(
                        id: words.count,
                        text: text,
                        startFrame: frameRate.frameFloor(seconds: Double(timing.start)),
                        endFrame: frameRate.frameCeil(seconds: Double(timing.end))
                    ))
                }
            }
        }
        return words
    }

    /// Extracts the clip's audio as mono float PCM at the requested rate.
    static func monoFloatAudio(url: URL, sampleRate: Double) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw CutEngineError.noAudioTrack(url)
        }
        let duration = try await asset.load(.duration).seconds

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw CutEngineError.audioReadFailed(url, reader.error)
        }

        var samples: [Float] = []
        // One allocation instead of ~25 doublings on a long take (which would
        // otherwise spike peak memory to 1.5x the final buffer).
        if duration.isFinite, duration > 0 {
            samples.reserveCapacity(Int(duration * sampleRate) + 1024)
        }
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            let count = length / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            var chunk = [Float](repeating: 0, count: count)
            let status = chunk.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(
                    block, atOffset: 0,
                    dataLength: count * MemoryLayout<Float>.size,
                    destination: $0.baseAddress!
                )
            }
            guard status == kCMBlockBufferNoErr else { continue }
            samples.append(contentsOf: chunk)
        }
        if reader.status == .failed {
            throw CutEngineError.audioReadFailed(url, reader.error)
        }
        return samples
    }
}
