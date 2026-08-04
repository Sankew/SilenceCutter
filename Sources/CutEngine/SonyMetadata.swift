import Foundation

/// Parses Sony's NonRealTimeMeta sidecar XML (the C####M01.XML files written
/// next to each clip by Alpha/FX-series cameras recording XAVC S into MP4).
///
/// Final Cut Pro ignores the timecode these cameras embed and assigns clips
/// 00:00:00:00 on import; the real start timecode lives here, in the
/// LtcChangeTable. CutEngine's FCPXML output is zero-based (matching FCP), so
/// this metadata is optional — used for real-timecode export modes and to
/// confirm a clip's exact frame rate without decoding it.
///
/// The LtcChange `value` decoding follows the approach of CommandPost's
/// MIT-licensed Sony Timecode toolbox (https://commandpost.fcp.cafe): the
/// 8 hex digits are byte-reversed BCD — FF SS MM HH — with SMPTE flag bits
/// in the high bits of each byte (drop-frame is bit 6 of the frames byte).
public struct SonyClipMetadata: Sendable, Equatable {
    public struct Timecode: Sendable, Equatable, CustomStringConvertible {
        public var hours: Int
        public var minutes: Int
        public var seconds: Int
        public var frames: Int
        public var isDropFrame: Bool

        public var description: String {
            let separator = isDropFrame ? ";" : ":"
            return String(
                format: "%02d:%02d:%02d\(separator)%02d",
                hours, minutes, seconds, frames
            )
        }
    }

    /// Total clip length in frames (Duration element).
    public var durationFrames: Int
    /// Nominal timecode base from LtcChangeTable (e.g. 30 for 29.97).
    public var tcFps: Int
    /// Start timecode decoded from the first LtcChange entry.
    public var startTimecode: Timecode?
    /// Capture frame rate string as written by the camera, e.g. "29.97p".
    public var captureFps: String?
    /// Recorded format frame rate string, e.g. "29.97p". Differs from
    /// captureFps for S&Q (slow & quick) recordings.
    public var formatFps: String?
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var audioChannels: Int?
    public var deviceModelName: String?

    /// The exact FrameRate implied by formatFps, for the rates Sony writes.
    public var frameRate: FrameRate? {
        switch formatFps {
        case "23.98p": .fps23_976
        case "24.00p", "24p": .fps24
        case "25.00p", "25p": .fps25
        case "29.97p": .fps29_97
        case "50.00p", "50p": .fps50
        case "59.94p": .fps59_94
        case "119.88p": .fps119_88
        default: nil
        }
    }

    /// Sidecar URL for a media file: 20260730_C5681.MP4 -> 20260730_C5681M01.XML.
    /// Sony writes uppercase, but prefer whichever variant actually exists.
    public static func sidecarURL(forMedia url: URL) -> URL {
        let base = url.deletingPathExtension().path
        let upper = URL(fileURLWithPath: base + "M01.XML")
        if FileManager.default.fileExists(atPath: upper.path) {
            return upper
        }
        let lower = URL(fileURLWithPath: base + "M01.xml")
        if FileManager.default.fileExists(atPath: lower.path) {
            return lower
        }
        return upper
    }

    public static func parse(contentsOf url: URL) throws -> SonyClipMetadata {
        let data = try Data(contentsOf: url)
        return try parse(data: data)
    }

    public static func parse(data: Data) throws -> SonyClipMetadata {
        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw SonyMetadataError.malformedXML(parser.parserError)
        }
        guard let duration = delegate.durationFrames else {
            throw SonyMetadataError.missingDuration
        }
        return SonyClipMetadata(
            durationFrames: duration,
            tcFps: delegate.tcFps ?? 30,
            startTimecode: delegate.firstLtcValue.flatMap {
                decodeBCDTimecode($0, tcFps: delegate.tcFps ?? 30)
            },
            captureFps: delegate.captureFps,
            formatFps: delegate.formatFps,
            pixelWidth: delegate.pixelWidth,
            pixelHeight: delegate.pixelHeight,
            audioChannels: delegate.audioChannels,
            deviceModelName: delegate.deviceModelName
        )
    }

    /// Decodes an LtcChange `value` (8 hex digits, byte-reversed BCD with SMPTE
    /// flag bits) into a timecode. Example: "61515007" -> 07:50:51;21 DF.
    public static func decodeBCDTimecode(_ value: String, tcFps: Int) -> Timecode? {
        guard value.count == 8 else { return nil }
        var bytes: [UInt8] = []
        var index = value.startIndex
        for _ in 0..<4 {
            let next = value.index(index, offsetBy: 2)
            guard let byte = UInt8(value[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        // Byte order in the string is FF SS MM HH.
        let (ff, ss, mm, hh) = (bytes[0], bytes[1], bytes[2], bytes[3])
        // High bits are SMPTE flags, masked off per-field; drop-frame is bit 6
        // of the frames byte and only meaningful for 30/60-base timecode.
        let isDropFrame = (tcFps % 30 == 0) && (ff & 0x40) != 0
        let frames = Int((ff >> 4) & 0x3) * 10 + Int(ff & 0xF)
        let seconds = Int((ss >> 4) & 0x7) * 10 + Int(ss & 0xF)
        let minutes = Int((mm >> 4) & 0x7) * 10 + Int(mm & 0xF)
        let hours = Int((hh >> 4) & 0x3) * 10 + Int(hh & 0xF)
        guard frames < tcFps, seconds < 60, minutes < 60, hours < 24 else { return nil }
        return Timecode(
            hours: hours, minutes: minutes, seconds: seconds,
            frames: frames, isDropFrame: isDropFrame
        )
    }

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        var durationFrames: Int?
        var tcFps: Int?
        var firstLtcValue: String?
        var captureFps: String?
        var formatFps: String?
        var pixelWidth: Int?
        var pixelHeight: Int?
        var audioChannels: Int?
        var deviceModelName: String?

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            switch elementName {
            case "Duration":
                durationFrames = attributes["value"].flatMap(Int.init)
            case "LtcChangeTable":
                tcFps = attributes["tcFps"].flatMap(Int.init)
            case "LtcChange":
                if firstLtcValue == nil, attributes["frameCount"] == "0" {
                    firstLtcValue = attributes["value"]
                }
            case "VideoFrame":
                captureFps = attributes["captureFps"]
                formatFps = attributes["formatFps"]
            case "VideoLayout":
                pixelWidth = attributes["pixel"].flatMap(Int.init)
                pixelHeight = attributes["numOfVerticalLine"].flatMap(Int.init)
            case "AudioFormat":
                audioChannels = attributes["numOfChannel"].flatMap(Int.init)
            case "Device":
                deviceModelName = attributes["modelName"]
            default:
                break
            }
        }
    }
}

public enum SonyMetadataError: Error {
    case malformedXML(Error?)
    case missingDuration
}
