import AppKit
import AVKit
import CutEngine
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var model = AppModel()
    @State private var isTargeted = false
    @State private var exportedURL: URL?
    @State private var showAdvanced = false
    @State private var timelineZoom: Double = 1

    var body: some View {
        Group {
            if let clip = model.clip {
                editor(clip: clip)
            } else {
                dropZone
            }
        }
        .frame(minWidth: 1000, minHeight: 560)
        .animation(.default, value: model.clip == nil)
        .overlay {
            if model.isLoading, model.clip != nil {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    ProgressView("Analyzing…")
                }
                .transition(.opacity)
            }
        }
        .onChange(of: model.clip?.name) {
            exportedURL = nil
        }
    }

    // MARK: - Drop zone

    private var dropZone: some View {
        VStack(spacing: 12) {
            Image(systemName: "scissors.badge.ellipsis")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Drop a clip to cut silences")
                .font(.title2)
            Text("MP4, MOV — Sony XAVC S sidecars are read automatically")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Choose Clip…") { openPanel() }
                .keyboardShortcut("o")
            if model.isLoading {
                ProgressView().padding(.top, 8)
            }
            if let message = model.errorMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(
                    isTargeted ? Color.accentColor : .secondary.opacity(0.3),
                    style: .init(lineWidth: 2, dash: [8, 6])
                )
                .padding(24)
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { await model.load(url: url) }
            return true
        } isTargeted: {
            isTargeted = $0
        }
    }

    // MARK: - Editor

    private func editor(clip: SourceClip) -> some View {
        HSplitView {
            // Vertical split: viewer above, timeline below — drag to give
            // either one more room, the way an NLE lets you.
            VSplitView {
                VStack(alignment: .leading, spacing: 10) {
                    header(clip: clip)
                    if let player = model.player {
                        VideoPlayer(player: player)
                            .aspectRatio(
                                CGSize(width: clip.width, height: clip.height),
                                contentMode: .fit
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .padding(.horizontal)
                    }
                }
                .frame(minHeight: 200, idealHeight: 460)

                VStack(alignment: .leading, spacing: 8) {
                    controlBar
                    timeline(clip: clip)
                }
                .frame(minHeight: 120, idealHeight: 190, maxHeight: 460)
                .padding(.bottom, 8)
            }
            .frame(minWidth: 620, idealWidth: 900)

            TranscriptView(model: model)
                .frame(minWidth: 240, idealWidth: 340)
        }
    }

    private func timeline(clip: SourceClip) -> some View {
        TimelineView(
                    thumbnails: model.thumbnails,
                    levels: model.levels,
                    windowDuration: model.windowDuration,
                    segments: model.segments,
                    frameRate: clip.frameRate,
                    sourceDuration: model.sourceDuration,
                    editedDuration: model.editedDuration,
                    playheadFrame: model.previewEdited
                        ? model.playheadEditedFrame
                        : model.playheadSourceFrame,
                    showEdited: model.previewEdited,
                    onSeek: { seconds in
                        if model.previewEdited {
                            model.seekToEditedSeconds(seconds)
                        } else {
                            model.seekToSourceSeconds(seconds)
                        }
                    },
            zoom: $timelineZoom
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal)
    }

    private func header(clip: SourceClip) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(clip.name).font(.headline)
                Text("\(clip.width)×\(clip.height) @ \(String(format: "%.3f", clip.frameRate.fps)) fps\(sonySuffix) · keeping \(timeString(model.keptDuration)) of \(timeString(model.sourceDuration)) in \(model.segments.count) segments")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Another…") { openPanel() }
            Button("Export FCPXML…") { export(openAfter: false) }
                .keyboardShortcut("e")
            Button("Send to Final Cut Pro") { export(openAfter: true) }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(model.segments.isEmpty)
        }
        .padding([.top, .horizontal])
    }

    private var controlBar: some View {
        HStack(spacing: 12) {
            Button {
                model.togglePlayback()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 22)
            }
            .help("Play/pause (Space)")

            Picker("", selection: $model.previewEdited) {
                Text("Edited").tag(true)
                Text("Original").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
            .help("Preview the finished edit (cuts skipped) or the raw clip")

            Divider().frame(height: 18)

            Picker("", selection: $model.preset) {
                ForEach(AppModel.Preset.allCases.filter { $0 != .custom }) { preset in
                    Text(preset.rawValue).tag(preset)
                }
                if model.preset == .custom {
                    Text("Custom").tag(AppModel.Preset.custom)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 280)
            .help("How aggressively pauses are cut")

            Spacer()

            if let exportedURL {
                Text("Exported \(exportedURL.lastPathComponent)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 2) {
                Button {
                    timelineZoom = max(1, timelineZoom / 1.6)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .disabled(timelineZoom <= 1)
                Button {
                    timelineZoom = min(30, timelineZoom * 1.6)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .disabled(timelineZoom >= 30)
            }
            .help("Zoom the timeline (or pinch on the trackpad)")

            Button {
                showAdvanced.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .help("Advanced tuning")
            .popover(isPresented: $showAdvanced, arrowEdge: .bottom) {
                advancedPopover
            }
        }
        .padding(.horizontal)
    }

    private var advancedPopover: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            GridRow {
                Toggle(
                    "Auto threshold (currently \(String(format: "%.1f", model.appliedThresholdDB)) dB)",
                    isOn: $model.autoThreshold
                )
                .gridCellColumns(2)
            }
            GridRow {
                Text("Threshold")
                Slider(value: $model.manualThresholdDB, in: -80 ... -15) {
                    EmptyView()
                } minimumValueLabel: {
                    Text("−80")
                } maximumValueLabel: {
                    Text("−15 dB")
                }
                .disabled(model.autoThreshold)
            }
            GridRow {
                Text("Min silence")
                slider($model.minSilenceDuration, in: 0.2...3, unit: "s")
            }
            GridRow {
                Text("Min speech")
                slider($model.minSpeechDuration, in: 0.1...2, unit: "s")
            }
            GridRow {
                Text("Pad before")
                slider($model.padBefore, in: 0...1, unit: "s")
            }
            GridRow {
                Text("Pad after")
                slider($model.padAfter, in: 0...1, unit: "s")
            }
            GridRow {
                Toggle("Match wide-gamut (HDR) library", isOn: $model.wideGamutProject)
                    .gridCellColumns(2)
                    .help("Declares the project in Rec. 2020 so libraries set to Wide Gamut HDR import without a color processing warning. Your footage keeps its own color space either way.")
            }
        }
        .padding(16)
        .frame(width: 380)
    }

    private var sonySuffix: String {
        guard let sony = model.sony else { return "" }
        let device = sony.deviceModelName ?? "Sony"
        let tc = sony.startTimecode.map { " · TC \($0.description)" } ?? ""
        return " · \(device)\(tc)"
    }

    private func slider(
        _ value: Binding<Double>, in range: ClosedRange<Double>, unit: String
    ) -> some View {
        let tracked = Binding(
            get: { value.wrappedValue },
            set: {
                value.wrappedValue = $0
                model.noteManualParameterChange()
            }
        )
        return HStack {
            Slider(value: tracked, in: range)
            Text(String(format: "%.2f %@", value.wrappedValue, unit))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
    }

    // MARK: - Actions

    private func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.load(url: url) }
    }

    private func export(openAfter: Bool) {
        guard let xml = model.fcpxml(), let clip = model.clip else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [
            UTType(filenameExtension: "fcpxml") ?? .xml
        ]
        panel.nameFieldStringValue = "\(clip.name)-cut.fcpxml"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try xml.write(to: url, atomically: true, encoding: .utf8)
            exportedURL = url
            if openAfter {
                NSWorkspace.shared.open(url)
            }
        } catch {
            model.errorMessage = String(describing: error)
        }
    }

    private func timeString(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
