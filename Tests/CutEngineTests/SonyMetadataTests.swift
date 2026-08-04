import Foundation
import Testing
@testable import CutEngine

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(
        forResource: name, withExtension: "XML", subdirectory: "Fixtures"
    ))
    return try Data(contentsOf: url)
}

@Suite struct SonyMetadataTests {
    @Test func parsesA6700Sidecar_C5705() throws {
        let meta = try SonyClipMetadata.parse(data: fixture("20260802_C5705M01"))
        #expect(meta.durationFrames == 1185)
        #expect(meta.tcFps == 30)
        #expect(meta.formatFps == "29.97p")
        #expect(meta.frameRate == .fps29_97)
        #expect(meta.pixelWidth == 3840)
        #expect(meta.pixelHeight == 2160)
        #expect(meta.audioChannels == 2)
        #expect(meta.deviceModelName == "ILCE-6700")

        let tc = try #require(meta.startTimecode)
        #expect(tc.description == "07:50:51;21")
        #expect(tc.isDropFrame)
    }

    @Test func parsesA6700Sidecar_C5681() throws {
        let meta = try SonyClipMetadata.parse(data: fixture("20260730_C5681M01"))
        #expect(meta.durationFrames == 18705)
        let tc = try #require(meta.startTimecode)
        #expect(tc.description == "07:02:15;10")
    }

    /// Cross-check: end-TC minus start-TC must equal the stated frame duration.
    /// C5681 runs 07:02:15;10 -> 07:12:39;12 over 18704 frames of 29.97 DF.
    @Test func timecodeSpanMatchesDuration_C5681() throws {
        let start = try #require(SonyClipMetadata.decodeBCDTimecode("50150207", tcFps: 30))
        let end = try #require(SonyClipMetadata.decodeBCDTimecode("52391207", tcFps: 30))
        #expect(start.description == "07:02:15;10")
        #expect(end.description == "07:12:39;12")

        // Drop-frame timecode: 2 frame numbers skipped per minute except every
        // 10th minute, so elapsed frames = nominal frames - dropped frames.
        func nominalFrames(_ tc: SonyClipMetadata.Timecode) -> Int {
            ((tc.hours * 60 + tc.minutes) * 60 + tc.seconds) * 30 + tc.frames
        }
        func droppedFrames(_ tc: SonyClipMetadata.Timecode) -> Int {
            let totalMinutes = tc.hours * 60 + tc.minutes
            return 2 * (totalMinutes - totalMinutes / 10)
        }
        let elapsed = (nominalFrames(end) - droppedFrames(end))
            - (nominalFrames(start) - droppedFrames(start))
        #expect(elapsed == 18704)
    }

    @Test func rejectsInvalidBCD() {
        #expect(SonyClipMetadata.decodeBCDTimecode("XYZ12345", tcFps: 30) == nil)
        #expect(SonyClipMetadata.decodeBCDTimecode("1234", tcFps: 30) == nil)
    }

    @Test func sidecarURLDerivation() {
        let media = URL(fileURLWithPath: "/footage/20260730_C5681.MP4")
        #expect(
            SonyClipMetadata.sidecarURL(forMedia: media).lastPathComponent
                == "20260730_C5681M01.XML"
        )
    }
}
