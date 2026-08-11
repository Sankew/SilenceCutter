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

/// On-device transcription via WhisperKit (open-source Whisper on CoreML /
/// the Neural Engine). The model is fixed to `base.en` (~150 MB); WhisperKit
/// downloads it automatically on first use into Application Support, so the
/// app bundle stays small and no audio ever leaves the machine.
public struct TranscriptionEngine: Sendable {
    /// Fixed model: English-only Whisper base — the accuracy/size/speed sweet
    /// spot for clean dialogue like a wireless-mic talking head.
    public static let modelName = "base.en"

    public init() {}

    /// Transcribes the clip's audio and returns words snapped to frames.
    public func transcribe(
        url: URL,
        frameRate: FrameRate,
        progress: (@Sendable (String) -> Void)? = nil
    ) async throws -> [TranscriptWord] {
        progress?("Preparing speech model…")
        let config = WhisperKitConfig(model: Self.modelName)
        let whisper = try await WhisperKit(config)

        progress?("Reading audio…")
        // Whisper expects 16 kHz mono float PCM; extract it ourselves with
        // the same audio-only AVAssetReader strategy as silence detection
        // (WhisperKit's own file loader doesn't handle video containers).
        let audio = try Self.monoFloatAudio(url: url, sampleRate: 16_000)

        progress?("Transcribing…")
        let results = try await whisper.transcribe(
            audioArray: audio,
            decodeOptions: DecodingOptions(wordTimestamps: true)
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
    static func monoFloatAudio(url: URL, sampleRate: Double) throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var loadedTrack: AVAssetTrack?
        Task {
            loadedTrack = try? await asset.loadTracks(withMediaType: .audio).first
            semaphore.signal()
        }
        semaphore.wait()
        guard let track = loadedTrack else {
            throw CutEngineError.noAudioTrack(url)
        }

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
