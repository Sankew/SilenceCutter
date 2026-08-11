import AVFoundation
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

    // Transcription state.
    enum TranscriptState: Equatable {
        case none
        case working(String)
        case ready
        case failed(String)
    }
    private(set) var transcriptState: TranscriptState = .none
    private(set) var transcript: [TranscriptWord] = []
    private var transcriptionTask: Task<Void, Never>?

    // Text-based cuts: explicit frame ranges removed via transcript selection.
    private(set) var manualCutRanges: [Range<Int>] = []
    private var manualCutUndoStack: [[Range<Int>]] = []

    /// Playback preview of the source clip.
    private(set) var player: AVPlayer?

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
        let base = builder.segments(
            silences: silences,
            clipDuration: clip.frameRate.seconds(forFrames: clip.totalFrames),
            frameRate: clip.frameRate
        )
        return CutListBuilder.subtracting(manualCutRanges, from: base)
    }

    // MARK: - Text-based cuts

    /// Cuts the time span covered by a run of selected words.
    func cutWords(_ words: [TranscriptWord]) {
        guard let first = words.first, let last = words.last else { return }
        manualCutUndoStack.append(manualCutRanges)
        manualCutRanges.append(first.startFrame..<max(last.endFrame, first.startFrame + 1))
    }

    /// Restores any manual cuts overlapping the selected words.
    func restoreWords(_ words: [TranscriptWord]) {
        guard let first = words.first, let last = words.last else { return }
        let span = first.startFrame..<max(last.endFrame, first.startFrame + 1)
        manualCutUndoStack.append(manualCutRanges)
        manualCutRanges.removeAll { $0.overlaps(span) }
    }

    func undoManualCut() {
        guard let previous = manualCutUndoStack.popLast() else { return }
        manualCutRanges = previous
    }

    var canUndoManualCut: Bool { !manualCutUndoStack.isEmpty }

    /// The transcript grouped into sentence rows for the editing list.
    var sentences: [TranscriptSentence] {
        guard let clip else { return [] }
        return SentenceGrouper.sentences(from: transcript, frameRate: clip.frameRate)
    }

    /// Cuts each selected sentence's span (one undo step for the batch).
    func cutSentences(_ selected: [TranscriptSentence]) {
        guard !selected.isEmpty else { return }
        manualCutUndoStack.append(manualCutRanges)
        manualCutRanges.append(contentsOf: selected.map { $0.frameRange() })
    }

    /// Restores manual cuts overlapping the selected sentences.
    func restoreSentences(_ selected: [TranscriptSentence]) {
        guard !selected.isEmpty else { return }
        manualCutUndoStack.append(manualCutRanges)
        manualCutRanges.removeAll { range in
            selected.contains { range.overlaps($0.frameRange()) }
        }
    }

    /// Whether a sentence is inside a manual (text-selection) cut.
    func isManuallyCut(_ sentence: TranscriptSentence) -> Bool {
        manualCutRanges.contains { $0.overlaps(sentence.frameRange()) }
    }

    /// Whether any part of the sentence survives into the exported timeline.
    func isKept(_ sentence: TranscriptSentence) -> Bool {
        segments.contains {
            ($0.startFrame..<($0.startFrame + $0.frameCount))
                .overlaps(sentence.frameRange())
        }
    }

    /// Timecode label for a sentence's start, e.g. "1:07".
    func timecode(_ sentence: TranscriptSentence) -> String {
        guard let clip else { return "" }
        let total = Int(clip.frameRate.seconds(forFrames: sentence.startFrame).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Seeks the preview player to a sentence.
    func seek(to sentence: TranscriptSentence) {
        guard let clip else { return }
        let seconds = clip.frameRate.seconds(forFrames: sentence.startFrame)
        player?.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 30_000),
            toleranceBefore: .zero, toleranceAfter: .zero
        )
    }

    private func startTranscription(url: URL, frameRate: FrameRate) {
        transcriptionTask?.cancel()
        transcript = []
        transcriptState = .working("Preparing…")
        transcriptionTask = Task {
            do {
                let words = try await TranscriptionEngine().transcribe(
                    url: url,
                    frameRate: frameRate,
                    progress: { message in
                        Task { @MainActor [weak self] in
                            self?.transcriptState = .working(message)
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                transcript = words
                transcriptState = .ready
            } catch {
                guard !Task.isCancelled else { return }
                transcriptState = .failed(String(describing: error))
            }
        }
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
            manualCutRanges = []
            manualCutUndoStack = []
            player = AVPlayer(url: url)
            startTranscription(url: url, frameRate: probed.frameRate)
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
