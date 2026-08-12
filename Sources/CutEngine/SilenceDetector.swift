import AVFoundation
import Accelerate

/// Scans a media file's audio track and reports the silent stretches.
///
/// Reads audio only (video is never decoded), downmixed to mono float PCM by
/// AVAssetReader, then measures RMS level per fixed-size window with vDSP.
/// A run of consecutive windows below the threshold is a silence interval.
public struct SilenceDetector: Sendable {
    public struct Parameters: Sendable {
        /// Level below which a window counts as silence, in dBFS.
        public var thresholdDB: Float
        /// Analysis window length in seconds. 20ms gives ~50 measurements/second,
        /// plenty for cut decisions that get snapped to frames anyway.
        public var windowDuration: Double

        public init(thresholdDB: Float = -35, windowDuration: Double = 0.02) {
            self.thresholdDB = thresholdDB
            self.windowDuration = windowDuration
        }
    }

    /// A detected silent stretch, in seconds from the start of the file.
    public struct Silence: Equatable, Sendable {
        public var start: Double
        public var end: Double
        public var duration: Double { end - start }

        public init(start: Double, end: Double) {
            self.start = start
            self.end = end
        }
    }

    public let parameters: Parameters

    public init(parameters: Parameters = Parameters()) {
        self.parameters = parameters
    }

    public func detectSilences(in url: URL) async throws -> [Silence] {
        let levels = try await windowLevels(in: url)
        return Self.silences(
            fromWindowLevels: levels,
            windowDuration: parameters.windowDuration,
            thresholdDB: parameters.thresholdDB
        )
    }

    /// Per-window RMS levels in dBFS for the whole file — the raw material for
    /// silence classification, level statistics, and waveform display.
    public func windowLevels(in url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
            throw CutEngineError.noAudioTrack(url)
        }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            // Sony XAVC S stores big-endian PCM and AVAssetReader preserves
            // source endianness unless told otherwise — request native LE
            // explicitly or every sample arrives byte-swapped.
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw CutEngineError.audioReadFailed(url, reader.error)
        }

        var sampleRate = 48_000.0
        if let desc = try await audioTrack.load(.formatDescriptions).first,
           let asbd = desc.audioStreamBasicDescription {
            sampleRate = asbd.mSampleRate
        }
        let windowSamples = max(1, Int(sampleRate * parameters.windowDuration))

        var carry: [Float] = []
        var windowRMSdB: [Float] = []

        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            // Sample buffers are not guaranteed contiguous; copy out rather
            // than taking a data pointer (which only covers the first region).
            let length = CMBlockBufferGetDataLength(block)
            let sampleCount = length / MemoryLayout<Float>.size
            guard sampleCount > 0 else { continue }
            var samples = [Float](repeating: 0, count: sampleCount)
            let status = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(
                    block, atOffset: 0,
                    dataLength: sampleCount * MemoryLayout<Float>.size,
                    destination: $0.baseAddress!
                )
            }
            guard status == kCMBlockBufferNoErr else { continue }
            carry.append(contentsOf: samples)

            var offset = 0
            while carry.count - offset >= windowSamples {
                let rms = carry[offset..<(offset + windowSamples)].withUnsafeBufferPointer {
                    var value: Float = 0
                    vDSP_rmsqv($0.baseAddress!, 1, &value, vDSP_Length(windowSamples))
                    return value
                }
                windowRMSdB.append(rms > 0 ? 20 * log10(rms) : -160)
                offset += windowSamples
            }
            carry.removeFirst(offset)
        }

        if reader.status == .failed {
            throw CutEngineError.audioReadFailed(url, reader.error)
        }
        // Trailing partial window: count it using whatever samples remain.
        if !carry.isEmpty {
            let rms = carry.withUnsafeBufferPointer {
                var value: Float = 0
                vDSP_rmsqv($0.baseAddress!, 1, &value, vDSP_Length(carry.count))
                return value
            }
            windowRMSdB.append(rms > 0 ? 20 * log10(rms) : -160)
        }

        return windowRMSdB
    }

    /// Pure conversion from per-window levels to silence intervals. Public so
    /// callers holding cached levels (UI sliders) can reclassify instantly
    /// without re-reading the file.
    public static func silences(
        fromWindowLevels levels: [Float],
        windowDuration: Double,
        thresholdDB: Float
    ) -> [Silence] {
        var result: [Silence] = []
        var runStart: Int? = nil
        for (index, level) in levels.enumerated() {
            if level < thresholdDB {
                if runStart == nil { runStart = index }
            } else if let start = runStart {
                result.append(Silence(
                    start: Double(start) * windowDuration,
                    end: Double(index) * windowDuration
                ))
                runStart = nil
            }
        }
        if let start = runStart {
            result.append(Silence(
                start: Double(start) * windowDuration,
                end: Double(levels.count) * windowDuration
            ))
        }
        return result
    }
}

public enum CutEngineError: Error, CustomStringConvertible {
    case noAudioTrack(URL)
    case audioReadFailed(URL, Error?)
    case noVideoTrack(URL)
    case unrecognizedFrameRate(URL, Double)
    case emptyMedia(URL)
    case fileNotFound(URL)

    public var description: String {
        switch self {
        case .fileNotFound(let url):
            "No file at \(url.path)"
        case .noAudioTrack(let url):
            "No audio track in \(url.lastPathComponent)"
        case .audioReadFailed(let url, let error):
            "Failed reading audio from \(url.lastPathComponent): \(error.map(String.init(describing:)) ?? "unknown error")"
        case .noVideoTrack(let url):
            "No video track in \(url.lastPathComponent)"
        case .unrecognizedFrameRate(let url, let fps):
            "Unrecognized frame rate \(fps) in \(url.lastPathComponent)"
        case .emptyMedia(let url):
            "\(url.lastPathComponent) has no usable video duration"
        }
    }
}
