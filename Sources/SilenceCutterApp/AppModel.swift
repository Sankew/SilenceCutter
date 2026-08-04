import CutEngine
import Foundation
import Observation

/// UI state and the live recomputation pipeline. The expensive work (probing
/// the clip, reading audio levels) happens once per loaded clip; everything
/// the sliders touch — threshold, silence classification, cut list — is pure
/// math over the cached window levels and recomputes instantly.
@MainActor
@Observable
final class AppModel {
    // Loaded clip state (set once per file).
    private(set) var clip: SourceClip?
    private(set) var levels: [Float] = []
    private(set) var stats: AudioLevelStats?
    private(set) var sony: SonyClipMetadata?
    private(set) var isLoading = false
    var errorMessage: String?

    enum Preset: String, CaseIterable, Identifiable {
        case gentle = "Gentle"
        case balanced = "Balanced"
        case aggressive = "Aggressive"
        case custom = "Custom"

        var id: String { rawValue }

        var parameters: CutListBuilder.Parameters? {
            switch self {
            case .gentle: .gentle
            case .balanced: .balanced
            case .aggressive: .aggressive
            case .custom: nil
            }
        }
    }

    // Tunable parameters (drive live recomputation).
    var autoThreshold = true
    var manualThresholdDB: Double = -45
    /// Declare the project in Rec. 2020 to match Wide Gamut HDR libraries
    /// (FCP's default library mode). Media colorimetry is unaffected.
    var wideGamutProject = true
    var minSilenceDuration = 0.6
    var minSpeechDuration = 0.25
    var padBefore = 0.15
    var padAfter = 0.25

    var preset: Preset = .balanced {
        didSet {
            guard let params = preset.parameters else { return }
            applyingPreset = true
            minSilenceDuration = params.minSilenceDuration
            minSpeechDuration = params.minSpeechDuration
            padBefore = params.padBefore
            padAfter = params.padAfter
            applyingPreset = false
        }
    }
    /// Guards against slider writes triggered by preset application
    /// bouncing the preset back to .custom.
    private var applyingPreset = false

    /// Call from slider bindings: any manual parameter change means custom.
    func noteManualParameterChange() {
        if !applyingPreset, preset != .custom {
            preset = .custom
        }
    }

    let windowDuration = 0.02

    var appliedThresholdDB: Float {
        if autoThreshold, let stats {
            return stats.suggestedThresholdDB
        }
        return Float(manualThresholdDB)
    }

    var silences: [SilenceDetector.Silence] {
        guard !levels.isEmpty else { return [] }
        return SilenceDetector.silences(
            fromWindowLevels: levels,
            windowDuration: windowDuration,
            thresholdDB: appliedThresholdDB
        )
    }

    var segments: [CutListBuilder.Segment] {
        guard let clip else { return [] }
        let builder = CutListBuilder(parameters: .init(
            minSilenceDuration: minSilenceDuration,
            minSpeechDuration: minSpeechDuration,
            padBefore: padBefore,
            padAfter: padAfter
        ))
        return builder.segments(
            silences: silences,
            clipDuration: clip.frameRate.seconds(forFrames: clip.totalFrames),
            frameRate: clip.frameRate
        )
    }

    var sourceDuration: Double {
        guard let clip else { return 0 }
        return clip.frameRate.seconds(forFrames: clip.totalFrames)
    }

    var keptDuration: Double {
        guard let clip else { return 0 }
        let frames = segments.reduce(0) { $0 + $1.frameCount }
        return clip.frameRate.seconds(forFrames: frames)
    }

    func load(url: URL) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let probed = try await CutEngine.probe(url: url)
            let detector = SilenceDetector(parameters: .init(windowDuration: windowDuration))
            let windowLevels = try await detector.windowLevels(in: url)
            clip = probed
            levels = windowLevels
            stats = AudioLevelStats(windowLevels: windowLevels)
            sony = try? SonyClipMetadata.parse(
                contentsOf: SonyClipMetadata.sidecarURL(forMedia: url)
            )
        } catch {
            errorMessage = String(describing: error)
            clip = nil
            levels = []
            stats = nil
            sony = nil
        }
    }

    func fcpxml() -> String? {
        guard let clip else { return nil }
        return FCPXMLExporter().document(
            clip: clip,
            segments: segments,
            options: .init(
                projectName: "\(clip.name) (cut)",
                wideGamutProject: wideGamutProject
            )
        )
    }
}
