import Foundation
import Testing
@testable import CutEngine

@Suite struct FCPXMLExporterTests {
    let clip = SourceClip(
        // Path deliberately contains spaces: media-rep src must percent-encode.
        url: URL(fileURLWithPath: "/Volumes/Media/A Roll/20260730_C5681.MP4"),
        totalFrames: 18705,
        frameRate: .fps29_97,
        width: 3840,
        height: 2160
    )

    func document(segments: [CutListBuilder.Segment]) -> String {
        FCPXMLExporter().document(
            clip: clip,
            segments: segments,
            options: .init(projectName: "Test Project")
        )
    }

    @Test func emitsSpikeEquivalentStructure() {
        let xml = document(segments: [
            .init(startFrame: 300, frameCount: 150),
            .init(startFrame: 600, frameCount: 120),
            .init(startFrame: 900, frameCount: 90),
        ])
        #expect(xml.contains(#"<fcpxml version="1.13">"#))
        #expect(xml.contains(#"frameDuration="1001/30000s""#))
        #expect(xml.contains(#"name="FFVideoFormat3840x2160p2997""#))
        // Asset is zero-based — the Sony-safety invariant.
        #expect(xml.contains(#"start="0s""#))
        #expect(xml.contains(#"duration="18723705/30000s""#))
        // Space in path must be percent-encoded in the media-rep src URL.
        #expect(xml.contains("/Volumes/Media/A%20Roll/20260730_C5681.MP4"))
        // Cuts: exact rationals, offsets accumulate.
        #expect(xml.contains(#"offset="0s" name="20260730_C5681 - 1" start="300300/30000s" duration="150150/30000s""#))
        #expect(xml.contains(#"offset="150150/30000s" name="20260730_C5681 - 2" start="600600/30000s""#))
        #expect(xml.contains(#"offset="270270/30000s" name="20260730_C5681 - 3" start="900900/30000s""#))
        // Sequence duration is the sum of kept frames (360 frames).
        #expect(xml.contains(#"duration="360360/30000s" tcStart="0s" tcFormat="NDF""#))
    }

    @Test func integerRateUsesCleanRationals() {
        let clip25 = SourceClip(
            url: URL(fileURLWithPath: "/tmp/clip.mov"),
            totalFrames: 250, frameRate: .fps25, width: 1920, height: 1080
        )
        let xml = FCPXMLExporter().document(
            clip: clip25,
            segments: [.init(startFrame: 25, frameCount: 50)],
            options: .init(projectName: "P")
        )
        #expect(xml.contains(#"frameDuration="1/25s""#))
        #expect(xml.contains(#"name="FFVideoFormat1080p25""#))
        // 25 frames at 25fps is exactly 1 second -> "1s"; 50 frames -> "2s".
        #expect(xml.contains(#"start="1s" duration="2s""#))
    }

    @Test func escapesXMLSpecialCharactersInNames() {
        let xml = FCPXMLExporter().document(
            clip: clip,
            segments: [.init(startFrame: 0, frameCount: 30)],
            options: .init(eventName: "A & B", projectName: #"say "hi" <now>"#)
        )
        #expect(xml.contains(#"event name="A &amp; B""#))
        #expect(xml.contains(#"project name="say &quot;hi&quot; &lt;now&gt;""#))
    }

    @Test func unknownRasterOmitsFormatName() {
        let odd = SourceClip(
            url: URL(fileURLWithPath: "/tmp/odd.mov"),
            totalFrames: 100, frameRate: .fps29_97, width: 2048, height: 1080
        )
        let xml = FCPXMLExporter().document(
            clip: odd,
            segments: [.init(startFrame: 0, frameCount: 30)],
            options: .init(projectName: "P")
        )
        #expect(!xml.contains("FFVideoFormat"))
        #expect(xml.contains(#"<format id="r1" frameDuration="1001/30000s" width="2048" height="1080""#))
    }

    @Test func wideGamutProjectUsesRec2020SequenceFormat() {
        let xml = FCPXMLExporter().document(
            clip: clip,
            segments: [.init(startFrame: 0, frameCount: 30)],
            options: .init(projectName: "P", wideGamutProject: true)
        )
        // Asset keeps its true Rec. 709 colorimetry...
        #expect(xml.contains(#"<format id="r1" name="FFVideoFormat3840x2160p2997" frameDuration="1001/30000s" width="3840" height="2160" colorSpace="1-1-1 (Rec. 709)"/>"#))
        // ...while the sequence declares a Rec. 2020 working space.
        #expect(xml.contains(#"colorSpace="9-1-9 (Rec. 2020)""#))
        #expect(xml.contains(#"<sequence format="r3""#))
    }

    @Test func defaultProjectStaysRec709() {
        let xml = document(segments: [.init(startFrame: 0, frameCount: 30)])
        #expect(!xml.contains("Rec. 2020"))
        #expect(xml.contains(#"<sequence format="r1""#))
    }

    @Test func stableUIDIsDeterministic() {
        let a = FCPXMLExporter.stableUID(for: clip)
        let b = FCPXMLExporter.stableUID(for: clip)
        #expect(a == b)
    }

    /// Two different files with the same name and length must get different
    /// UIDs, or FCP would silently treat them as the same media.
    @Test func sameNameSameLengthDifferentPathsGetDistinctUIDs() {
        let a = SourceClip(
            url: URL(fileURLWithPath: "/cardA/clip.MP4"),
            totalFrames: 1000, frameRate: .fps29_97, width: 3840, height: 2160
        )
        let b = SourceClip(
            url: URL(fileURLWithPath: "/cardB/clip.MP4"),
            totalFrames: 1000, frameRate: .fps29_97, width: 3840, height: 2160
        )
        #expect(FCPXMLExporter.stableUID(for: a) != FCPXMLExporter.stableUID(for: b))
    }
}
