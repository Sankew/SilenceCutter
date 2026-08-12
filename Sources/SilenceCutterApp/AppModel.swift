import AVFoundation
import CutEngine
import Foundation
import Observation

/// UI state and the live recomputation pipeline. The expensive work (probing
/// the clip, reading audio levels, transcription) happens once per loaded
/// clip; everything the controls touch — threshold, silence classification,
/// cut list, retake choices — is pure math over cached data and recomputes
/// instantly.
@MainActor
@Observable
final class AppModel {
    // MARK: - Loaded clip state (set once per file)

    private(set) var clip: SourceClip?
    private(set) var levels: [Float] = []
    private(set) var stats: AudioLevelStats?
    private(set) var sony: SonyClipMetadata?
    private(set) var isLoading = false
    var errorMessage: String?

    /// Timeline filmstrip frames with their source timestamps, evenly spaced
    /// across the clip.
    struct Thumbnail: Identifiable {
        let id: Int
        let seconds: Double
        let image: CGImage
    }
    private(set) var thumbnails: [Thumbnail] = []
    private var thumbnailTask: Task<Void, Never>?

    // MARK: - Transcription

    enum TranscriptState: Equatable {
        case none
        case working(String)
        case ready
        case failed(String)
    }
    private(set) var transcriptState: TranscriptState = .none
    private(set) var transcript: [TranscriptWord] = []
    private var transcriptionTask: Task<Void, Never>?

    // MARK: - Cuts

    private(set) var manualCutRanges: [Range<Int>] = []
    private var manualCutUndoStack: [[Range<Int>]] = []

    // MARK: - Playback preview

    private(set) var player: AVPlayer?
    /// True: play the edit (cuts skipped); false: play the raw source.
    var previewEdited = true {
        didSet { applyPreviewMode() }
    }
    private(set) var playheadSourceFrame: Int?
    private(set) var isPlaying = false
    private var sourceAsset: AVURLAsset?
    private var editTimeline = EditTimeline(segments: [])
    private var compositionSegments: [CutListBuilder.Segment] = []
    private var timeObserver: (player: AVPlayer, token: Any)?

    // MARK: - Presets & tunables (persisted)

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

    var autoThreshold = true { didSet { persistSettings() } }
    var manualThresholdDB: Double = -45 { didSet { persistSettings() } }
    var minSilenceDuration = 0.6 { didSet { persistSettings() } }
    var minSpeechDuration = 0.25 { didSet { persistSettings() } }
    var padBefore = 0.15 { didSet { persistSettings() } }
    var padAfter = 0.25 { didSet { persistSettings() } }
    var wideGamutProject = true { didSet { persistSettings() } }
    var autoPickRetakes = true { didSet { persistSettings() } }

    var preset: Preset = .balanced {
        didSet {
            persistSettings()
            guard let params = preset.parameters else { return }
            applyingPreset = true
            minSilenceDuration = params.minSilenceDuration
            minSpeechDuration = params.minSpeechDuration
            padBefore = params.padBefore
            padAfter = params.padAfter
            applyingPreset = false
        }
    }
    @ObservationIgnored private var applyingPreset = false
    @ObservationIgnored private var restoringSettings = false

    let windowDuration = 0.02

    init() {
        restoreSettings()
    }

    // MARK: - Settings persistence

    private func restoreSettings() {
        restoringSettings = true
        defer { restoringSettings = false }
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "settings.v1.saved") != nil else { return }
        autoThreshold = defaults.bool(forKey: "settings.v1.autoThreshold")
        manualThresholdDB = defaults.double(forKey: "settings.v1.manualThresholdDB")
        minSilenceDuration = defaults.double(forKey: "settings.v1.minSilence")
        minSpeechDuration = defaults.double(forKey: "settings.v1.minSpeech")
        padBefore = defaults.double(forKey: "settings.v1.padBefore")
        padAfter = defaults.double(forKey: "settings.v1.padAfter")
        wideGamutProject = defaults.bool(forKey: "settings.v1.wideGamut")
        autoPickRetakes = defaults.bool(forKey: "settings.v1.autoPickRetakes")
        // Preset last: applying a named preset rewrites the sliders to the
        // same stored values; custom leaves them untouched.
        if let raw = defaults.string(forKey: "settings.v1.preset"),
           let saved = Preset(rawValue: raw) {
            preset = saved
        }
    }

    private func persistSettings() {
        guard !restoringSettings else { return }
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "settings.v1.saved")
        defaults.set(autoThreshold, forKey: "settings.v1.autoThreshold")
        defaults.set(manualThresholdDB, forKey: "settings.v1.manualThresholdDB")
        defaults.set(minSilenceDuration, forKey: "settings.v1.minSilence")
        defaults.set(minSpeechDuration, forKey: "settings.v1.minSpeech")
        defaults.set(padBefore, forKey: "settings.v1.padBefore")
        defaults.set(padAfter, forKey: "settings.v1.padAfter")
        defaults.set(wideGamutProject, forKey: "settings.v1.wideGamut")
        defaults.set(autoPickRetakes, forKey: "settings.v1.autoPickRetakes")
        defaults.set(preset.rawValue, forKey: "settings.v1.preset")
    }

    /// Call from slider bindings: any manual parameter change means custom.
    func noteManualParameterChange() {
        if !applyingPreset, preset != .custom {
            preset = .custom
        }
    }

    // MARK: - Derived pipeline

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
        return CutListBuilder.subtracting(
            manualCutRanges + retakeCutRanges,
            from: base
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

    // MARK: - Sentences & retakes

    var sentences: [TranscriptSentence] {
        guard let clip else { return [] }
        return SentenceGrouper.sentences(from: transcript, frameRate: clip.frameRate)
    }

    var retakeGroups: [RetakeGroup] {
        RetakeDetector.groups(in: sentences)
    }

    private(set) var preferredTakes: [Int: Int] = [:]

    private func chosenTakeID(for group: RetakeGroup) -> Int {
        if let preferred = preferredTakes[group.id],
           group.sentenceIDs.contains(preferred) {
            return preferred
        }
        return group.sentenceIDs.last ?? -1
    }

    /// Frame ranges removed because they are non-chosen takes.
    private var retakeCutRanges: [Range<Int>] {
        guard autoPickRetakes else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: sentences.map { ($0.id, $0) })
        return retakeGroups.flatMap { group -> [Range<Int>] in
            let chosen = chosenTakeID(for: group)
            return group.sentenceIDs
                .filter { $0 != chosen }
                .compactMap { byID[$0]?.frameRange() }
        }
    }

    /// Take badge info for a sentence, if it belongs to a retake group.
    func takeInfo(_ sentence: TranscriptSentence) -> (index: Int, count: Int, chosen: Bool)? {
        for group in retakeGroups {
            if let position = group.sentenceIDs.firstIndex(of: sentence.id) {
                return (
                    index: position + 1,
                    count: group.sentenceIDs.count,
                    chosen: chosenTakeID(for: group) == sentence.id
                )
            }
        }
        return nil
    }

    /// Makes this sentence the kept take of its group.
    func preferTake(_ sentence: TranscriptSentence) {
        guard let group = retakeGroups.first(where: {
            $0.sentenceIDs.contains(sentence.id)
        }) else { return }
        preferredTakes[group.id] = sentence.id
    }

    // MARK: - Text-based cuts

    func cutSentences(_ selected: [TranscriptSentence]) {
        guard !selected.isEmpty else { return }
        manualCutUndoStack.append(manualCutRanges)
        manualCutRanges.append(contentsOf: selected.map { $0.frameRange() })
    }

    func restoreSentences(_ selected: [TranscriptSentence]) {
        guard !selected.isEmpty else { return }
        manualCutUndoStack.append(manualCutRanges)
        manualCutRanges.removeAll { range in
            selected.contains { range.overlaps($0.frameRange()) }
        }
    }

    func undoManualCut() {
        guard let previous = manualCutUndoStack.popLast() else { return }
        manualCutRanges = previous
    }

    var canUndoManualCut: Bool { !manualCutUndoStack.isEmpty }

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

    func timecode(_ sentence: TranscriptSentence) -> String {
        guard let clip else { return "" }
        let total = Int(clip.frameRate.seconds(forFrames: sentence.startFrame).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - Playback

    /// The sentence under the playhead (for highlight and scroll-follow).
    var currentSentenceID: Int? {
        guard let frame = playheadSourceFrame else { return nil }
        return sentences.first {
            $0.frameRange().contains(frame)
        }?.id
    }

    func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
        } else {
            if previewEdited { refreshEditedItemIfStale() }
            player.play()
        }
    }

    func seek(to sentence: TranscriptSentence) {
        seek(toSourceFrame: sentence.startFrame)
    }

    /// Scrubbing entry point: tolerant seeking so dragging the playhead keeps
    /// up instead of queueing exact-frame decodes.
    func seekToSourceSeconds(_ seconds: Double) {
        guard let clip else { return }
        seek(toSourceFrame: clip.frameRate.frameFloor(seconds: seconds), precise: false)
    }

    /// Total length of the edit, in seconds.
    var editedDuration: Double { keptDuration }

    /// Playhead position measured on the edited timeline.
    var playheadEditedFrame: Int? {
        guard let frame = playheadSourceFrame else { return nil }
        return EditTimeline(segments: segments).editedFrame(forSourceFrame: frame)
    }

    /// Scrubbing on the edited timeline (clip-blocks view).
    func seekToEditedSeconds(_ seconds: Double) {
        guard let clip else { return }
        let edited = clip.frameRate.frameFloor(seconds: seconds)
        let source = EditTimeline(segments: segments).sourceFrame(forEditedFrame: edited)
        seek(toSourceFrame: source, precise: false)
    }

    private func seek(toSourceFrame frame: Int, precise: Bool = true) {
        guard let clip, let player else { return }
        let time: CMTime
        if previewEdited {
            refreshEditedItemIfStale()
            time = clip.frameRate.cmTime(
                forFrames: editTimeline.editedFrame(forSourceFrame: frame)
            )
        } else {
            time = clip.frameRate.cmTime(forFrames: frame)
        }
        let tolerance = precise
            ? CMTime.zero
            : CMTime(seconds: 0.15, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance)
        playheadSourceFrame = frame
    }

    /// Rebuilds the edited-preview composition when the cut list changed.
    private func refreshEditedItemIfStale() {
        guard previewEdited, let clip, let asset = sourceAsset, let player else { return }
        let current = segments
        guard current != compositionSegments else { return }

        let resumeFrame = playheadSourceFrame
        let composition = AVMutableComposition()
        for segment in current {
            let range = CMTimeRange(
                start: clip.frameRate.cmTime(forFrames: segment.startFrame),
                duration: clip.frameRate.cmTime(forFrames: segment.frameCount)
            )
            try? composition.insertTimeRange(range, of: asset, at: composition.duration)
        }
        compositionSegments = current
        editTimeline = EditTimeline(segments: current)
        player.replaceCurrentItem(with: AVPlayerItem(asset: composition))
        if let resumeFrame {
            let edited = editTimeline.editedFrame(forSourceFrame: resumeFrame)
            player.seek(
                to: clip.frameRate.cmTime(forFrames: edited),
                toleranceBefore: .zero, toleranceAfter: .zero
            )
        }
    }

    private func applyPreviewMode() {
        guard let player, let asset = sourceAsset, let clip else { return }
        let resumeFrame = playheadSourceFrame
        if previewEdited {
            compositionSegments = []  // force rebuild
            refreshEditedItemIfStale()
        } else {
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            if let resumeFrame {
                player.seek(
                    to: clip.frameRate.cmTime(forFrames: resumeFrame),
                    toleranceBefore: .zero, toleranceAfter: .zero
                )
            }
        }
    }

    private func attachTimeObserver(to player: AVPlayer) {
        if let existing = timeObserver {
            existing.player.removeTimeObserver(existing.token)
        }
        // 30 Hz: the playhead should glide, not tick.
        let interval = CMTime(value: 1, timescale: 30)
        let token = player.addPeriodicTimeObserver(
            forInterval: interval, queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                self?.updatePlayhead(time)
            }
        }
        timeObserver = (player, token)
    }

    private func updatePlayhead(_ time: CMTime) {
        guard let clip else { return }
        isPlaying = (player?.rate ?? 0) != 0
        let frame = clip.frameRate.frameFloor(seconds: max(0, time.seconds))
        playheadSourceFrame = previewEdited
            ? editTimeline.sourceFrame(forEditedFrame: frame)
            : frame
    }

    // MARK: - Loading & export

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
            preferredTakes = [:]
            playheadSourceFrame = nil
            compositionSegments = []
            let asset = AVURLAsset(url: url)
            sourceAsset = asset
            let newPlayer = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            player = newPlayer
            attachTimeObserver(to: newPlayer)
            if previewEdited {
                refreshEditedItemIfStale()
            }
            startTranscription(url: url, frameRate: probed.frameRate)
            startThumbnailGeneration(
                asset: asset,
                duration: probed.frameRate.seconds(forFrames: probed.totalFrames)
            )
        } catch {
            errorMessage = String(describing: error)
            clip = nil
            levels = []
            stats = nil
            sony = nil
        }
    }

    private func startThumbnailGeneration(asset: AVURLAsset, duration: Double) {
        thumbnailTask?.cancel()
        thumbnails = []
        // Enough frames that clip blocks still show distinct pictures when
        // zoomed in, without making generation feel slow.
        let count = 120
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 0, height: 120)
        // Filmstrip cells don't need frame-exact images; generous tolerance
        // lets the generator use keyframes, which is dramatically faster.
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let times = (0..<count).map {
            CMTime(
                seconds: duration * (Double($0) + 0.5) / Double(count),
                preferredTimescale: 600
            )
        }
        thumbnailTask = Task {
            var collected: [(Double, CGImage)] = []
            for await result in generator.images(for: times) {
                guard !Task.isCancelled else { return }
                if let image = try? result.image {
                    collected.append((result.requestedTime.seconds, image))
                }
            }
            collected.sort { $0.0 < $1.0 }
            guard !Task.isCancelled else { return }
            thumbnails = collected.enumerated().map {
                Thumbnail(id: $0.offset, seconds: $0.element.0, image: $0.element.1)
            }
        }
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
