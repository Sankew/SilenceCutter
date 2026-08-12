import AVFoundation

/// End-to-end pipeline: probe a clip, detect silences, build the cut list,
/// and emit FCPXML.
public struct CutEngine: Sendable {
    public var detector: SilenceDetector
    public var builder: CutListBuilder

    public init(
        detector: SilenceDetector = SilenceDetector(),
        builder: CutListBuilder = CutListBuilder()
    ) {
        self.detector = detector
        self.builder = builder
    }

    public struct Result: Sendable {
        public var clip: SourceClip
        public var silences: [SilenceDetector.Silence]
        public var segments: [CutListBuilder.Segment]
        public var fcpxml: String
        /// Sidecar metadata when a Sony C####M01.XML was found next to the clip.
        public var sonyMetadata: SonyClipMetadata?
        /// Level distribution over the whole clip.
        public var stats: AudioLevelStats
        /// The threshold actually used (differs from the detector parameter
        /// when adaptive thresholding is on).
        public var appliedThresholdDB: Float
    }

    /// - Parameter adaptiveThreshold: when true, the silence threshold is
    ///   derived from the clip's own level distribution (noise floor vs speech
    ///   level) instead of the fixed detector parameter — recommended, since
    ///   mic/receiver/camera gain staging varies widely between setups.
    public func process(
        url: URL,
        projectName: String? = nil,
        adaptiveThreshold: Bool = false,
        wideGamutProject: Bool = false
    ) async throws -> Result {
        let clip = try await Self.probe(url: url)
        let levels = try await detector.windowLevels(in: url)
        let stats = AudioLevelStats(windowLevels: levels)
        let threshold = adaptiveThreshold
            ? stats.suggestedThresholdDB
            : detector.parameters.thresholdDB
        let silences = SilenceDetector.silences(
            fromWindowLevels: levels,
            windowDuration: detector.parameters.windowDuration,
            thresholdDB: threshold
        )
        let segments = builder.segments(
            silences: silences,
            clipDuration: clip.frameRate.seconds(forFrames: clip.totalFrames),
            frameRate: clip.frameRate
        )
        let fcpxml = FCPXMLExporter().document(
            clip: clip,
            segments: segments,
            options: .init(
                projectName: projectName ?? "\(clip.name) (cut)",
                wideGamutProject: wideGamutProject
            )
        )
        let sidecar = SonyClipMetadata.sidecarURL(forMedia: url)
        let sony = try? SonyClipMetadata.parse(contentsOf: sidecar)
        return Result(
            clip: clip, silences: silences, segments: segments,
            fcpxml: fcpxml, sonyMetadata: sony,
            stats: stats, appliedThresholdDB: threshold
        )
    }

    /// Reads the clip's exact frame rate, dimensions, and audio layout from the
    /// container. The frame rate is taken from the video track's minFrameDuration
    /// rational and matched to a known exact rate so 29.97 is 30000/1001, not a
    /// rounded float.
    public static func probe(url: URL) async throws -> SourceClip {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CutEngineError.fileNotFound(url)
        }
        let asset = AVURLAsset(url: url)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw CutEngineError.noVideoTrack(url)
        }
        let (naturalSize, minFrameDuration, timeRange) = try await videoTrack.load(
            .naturalSize, .minFrameDuration, .timeRange
        )
        let measuredFPS = Double(minFrameDuration.timescale) / Double(minFrameDuration.value)
        guard let frameRate = FrameRate.closestKnown(toFPS: measuredFPS) else {
            throw CutEngineError.unrecognizedFrameRate(url, measuredFPS)
        }
        let totalFrames = frameRate.frameFloor(seconds: timeRange.duration.seconds)
        guard totalFrames > 0 else {
            throw CutEngineError.emptyMedia(url)
        }

        var audioChannels = 2
        var audioRate = 48_000
        if let audioTrack = try await asset.loadTracks(withMediaType: .audio).first,
           let desc = try await audioTrack.load(.formatDescriptions).first,
           let asbd = desc.audioStreamBasicDescription {
            audioChannels = Int(asbd.mChannelsPerFrame)
            audioRate = Int(asbd.mSampleRate)
        }

        return SourceClip(
            url: url,
            totalFrames: totalFrames,
            frameRate: frameRate,
            width: Int(naturalSize.width.rounded()),
            height: Int(naturalSize.height.rounded()),
            audioChannels: audioChannels,
            audioRate: audioRate
        )
    }
}
