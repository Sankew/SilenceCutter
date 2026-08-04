import CryptoKit
import Foundation

/// Describes a source clip as the FCPXML document needs it.
public struct SourceClip: Sendable {
    public var url: URL
    public var name: String
    public var totalFrames: Int
    public var frameRate: FrameRate
    public var width: Int
    public var height: Int
    public var audioChannels: Int
    public var audioRate: Int

    public init(
        url: URL,
        name: String? = nil,
        totalFrames: Int,
        frameRate: FrameRate,
        width: Int,
        height: Int,
        audioChannels: Int = 2,
        audioRate: Int = 48_000
    ) {
        self.url = url
        self.name = name ?? url.deletingPathExtension().lastPathComponent
        self.totalFrames = totalFrames
        self.frameRate = frameRate
        self.width = width
        self.height = height
        self.audioChannels = audioChannels
        self.audioRate = audioRate
    }
}

/// Generates a self-contained FCPXML 1.13 document: one event containing one
/// project whose primary storyline is the kept segments laid back-to-back.
///
/// Deliberate design choice for Sony MP4 compatibility: the asset is declared
/// with start="0s" and all segment times are zero-based offsets into the media
/// file — matching how FCP itself timestamps these clips on import (it ignores
/// the camera's embedded timecode). Camera timecode never enters this document,
/// so it can never disagree with FCP's view of the media.
public struct FCPXMLExporter: Sendable {
    public struct Options: Sendable {
        public var eventName: String
        public var projectName: String
        /// When true the sequence (project) declares a Rec. 2020 working color
        /// space, matching libraries set to Wide Gamut HDR color processing —
        /// avoids FCP's "different color processing mode" import warning. The
        /// asset keeps its true colorimetry either way; for SDR Rec. 709 media
        /// the rendered appearance is identical.
        public var wideGamutProject: Bool

        public init(
            eventName: String = "SilenceCutter",
            projectName: String,
            wideGamutProject: Bool = false
        ) {
            self.eventName = eventName
            self.projectName = projectName
            self.wideGamutProject = wideGamutProject
        }
    }

    public init() {}

    public func document(
        clip: SourceClip,
        segments: [CutListBuilder.Segment],
        options: Options
    ) -> String {
        let rate = clip.frameRate
        let formatName = Self.appleFormatName(
            width: clip.width, height: clip.height, frameRate: rate
        )
        let formatNameAttribute = formatName.map { " name=\"\($0)\"" } ?? ""
        let src = clip.url.absoluteString
        let totalDuration = segments.reduce(0) { $0 + $1.frameCount }
        let audioRateName = clip.audioRate % 1000 == 0
            ? "\(clip.audioRate / 1000)k"
            : "\(clip.audioRate)"

        // A separate format resource for the sequence when the project's
        // working space differs from the media's.
        let sequenceFormatID = options.wideGamutProject ? "r3" : "r1"
        let wideGamutFormat = options.wideGamutProject ? """

                <format id="r3"\(formatNameAttribute) frameDuration="\(rate.frameDurationString)" width="\(clip.width)" height="\(clip.height)" colorSpace="9-1-9 (Rec. 2020)"/>
        """ : ""

        var spine = ""
        var offsetFrames = 0
        for (index, segment) in segments.enumerated() {
            spine += """
                                <asset-clip ref="r2" offset="\(rate.rationalTime(forFrames: offsetFrames))" name="\(Self.escaped(clip.name)) - \(index + 1)" start="\(rate.rationalTime(forFrames: segment.startFrame))" duration="\(rate.rationalTime(forFrames: segment.frameCount))" audioRole="dialogue"/>

                """
            offsetFrames += segment.frameCount
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.13">
            <resources>
                <format id="r1"\(formatNameAttribute) frameDuration="\(rate.frameDurationString)" width="\(clip.width)" height="\(clip.height)" colorSpace="1-1-1 (Rec. 709)"/>\(wideGamutFormat)
                <asset id="r2" name="\(Self.escaped(clip.name))" uid="\(Self.escaped(Self.stableUID(for: clip)))" start="0s" duration="\(rate.rationalTime(forFrames: clip.totalFrames))" hasVideo="1" format="r1" hasAudio="1" audioSources="1" audioChannels="\(clip.audioChannels)" audioRate="\(clip.audioRate)">
                    <media-rep kind="original-media" src="\(Self.escaped(src))"/>
                </asset>
            </resources>
            <library>
                <event name="\(Self.escaped(options.eventName))">
                    <project name="\(Self.escaped(options.projectName))">
                        <sequence format="\(sequenceFormatID)" duration="\(rate.rationalTime(forFrames: totalDuration))" tcStart="0s" tcFormat="NDF" audioLayout="stereo" audioRate="\(audioRateName)">
                            <spine>
        \(spine)                    </spine>
                        </sequence>
                    </project>
                </event>
            </library>
        </fcpxml>
        """
    }

    /// FCP's built-in format names for common raster/rate combinations; omitted
    /// (attributes only) when there's no exact match, which FCP accepts.
    static func appleFormatName(width: Int, height: Int, frameRate: FrameRate) -> String? {
        let rateSuffix: String? = switch frameRate {
        case .fps23_976: "2398"
        case .fps24: "24"
        case .fps25: "25"
        case .fps29_97: "2997"
        case .fps30: "30"
        case .fps50: "50"
        case .fps59_94: "5994"
        case .fps60: "60"
        default: nil
        }
        guard let rateSuffix else { return nil }
        return switch (width, height) {
        case (3840, 2160): "FFVideoFormat3840x2160p\(rateSuffix)"
        case (1920, 1080): "FFVideoFormat1080p\(rateSuffix)"
        case (1280, 720): "FFVideoFormat720p\(rateSuffix)"
        default: nil
        }
    }

    /// Stable across re-exports of the same file so FCP recognizes the asset
    /// instead of duplicating it — but derived from the full path so two
    /// different files that share a name and length can never collide.
    static func stableUID(for clip: SourceClip) -> String {
        let identity = "\(clip.url.absoluteString)|\(clip.totalFrames)"
        let digest = SHA256.hash(data: Data(identity.utf8))
        let hex = digest.prefix(10).map { String(format: "%02X", $0) }.joined()
        return "SilenceCutter-\(hex)"
    }

    static func escaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
