import CutEngine
import SwiftUI

/// Final Cut Pro-style timeline.
///
/// In **Edited** mode the kept segments are drawn the way FCP draws a cut
/// storyline: discrete clip blocks laid end to end, each with its own
/// filmstrip over a blue audio band, separated by edit points. That is
/// literally the timeline that lands in Final Cut on export.
///
/// In **Original** mode the untouched clip is one continuous block with the
/// regions that will be removed dimmed in place, so you can see what is about
/// to be cut in the context of the whole take.
struct TimelineView: View {
    var thumbnails: [AppModel.Thumbnail]
    var levels: [Float]
    var windowDuration: Double
    var segments: [CutListBuilder.Segment]
    var frameRate: FrameRate
    var sourceDuration: Double
    var editedDuration: Double
    /// Playhead in source frames (Original mode) or edited frames (Edited mode).
    var playheadFrame: Int?
    var showEdited: Bool
    var onSeek: (Double) -> Void

    @Binding var zoom: Double
    @State private var gestureZoom: Double = 1

    private var effectiveZoom: Double {
        min(max(zoom * gestureZoom, 1), 30)
    }

    private var timelineDuration: Double {
        showEdited ? editedDuration : sourceDuration
    }

    var body: some View {
        GeometryReader { geometry in
            let contentWidth = max(geometry.size.width, 1) * effectiveZoom
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: effectiveZoom > 1) {
                    ZStack(alignment: .topLeading) {
                        if showEdited {
                            clipBlocks(width: contentWidth, height: geometry.size.height)
                        } else {
                            sourceBlock(width: contentWidth, height: geometry.size.height)
                        }
                        playhead(width: contentWidth, height: geometry.size.height)
                        scrollAnchors(width: contentWidth)
                    }
                    .frame(width: contentWidth, height: geometry.size.height)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { seek(atX: $0.location.x, width: contentWidth) }
                            .onEnded { seek(atX: $0.location.x, width: contentWidth) }
                    )
                }
                .onChange(of: playheadFrame) { _, frame in
                    guard effectiveZoom > 1, let frame, timelineDuration > 0 else { return }
                    let fraction = frameRate.seconds(forFrames: frame) / timelineDuration
                    let bucket = min(39, max(0, Int(fraction * 40)))
                    withAnimation(.linear(duration: 0.12)) {
                        proxy.scrollTo(bucket, anchor: .center)
                    }
                }
            }
            .gesture(
                MagnifyGesture()
                    .onChanged { gestureZoom = $0.magnification }
                    .onEnded { _ in
                        zoom = effectiveZoom
                        gestureZoom = 1
                    }
            )
        }
    }

    // MARK: - Edited: discrete clip blocks

    private func clipBlocks(width: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                let seconds = frameRate.seconds(forFrames: segment.frameCount)
                let blockWidth = editedDuration > 0
                    ? width * seconds / editedDuration
                    : 0
                clipBlock(segment: segment, width: max(blockWidth - 2, 1), height: height)
            }
        }
    }

    private func clipBlock(
        segment: CutListBuilder.Segment, width: CGFloat, height: CGFloat
    ) -> some View {
        let start = frameRate.seconds(forFrames: segment.startFrame)
        let end = frameRate.seconds(forFrames: segment.startFrame + segment.frameCount)

        return VStack(spacing: 0) {
            filmstrip(from: start, to: end, width: width, laneHeight: height * 0.58)
                .frame(height: height * 0.58)
                .clipped()
            waveformBand(from: start, to: end, width: width)
                .frame(maxHeight: .infinity)
        }
        .frame(width: width, height: height)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Original: one continuous block, cuts dimmed in place

    private func sourceBlock(width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            filmstrip(from: 0, to: sourceDuration, width: width, laneHeight: height * 0.58)
                .frame(height: height * 0.58)
                .clipped()
            waveformBand(from: 0, to: sourceDuration, width: width)
                .frame(maxHeight: .infinity)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay {
            Canvas { context, size in
                guard sourceDuration > 0 else { return }
                var cursor = 0.0
                var cuts: [(Double, Double)] = []
                for segment in segments {
                    let start = frameRate.seconds(forFrames: segment.startFrame)
                    let end = frameRate.seconds(
                        forFrames: segment.startFrame + segment.frameCount
                    )
                    if start > cursor { cuts.append((cursor, start)) }
                    cursor = end
                }
                if cursor < sourceDuration { cuts.append((cursor, sourceDuration)) }
                for (start, end) in cuts {
                    let x0 = size.width * start / sourceDuration
                    let x1 = size.width * end / sourceDuration
                    context.fill(
                        Path(CGRect(x: x0, y: 0, width: max(1, x1 - x0), height: size.height)),
                        with: .color(.black.opacity(0.55))
                    )
                }
            }
            .allowsHitTesting(false)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Lane content

    /// Filmstrip for a source time range, drawn the way FCP does it: whole
    /// frames at their natural aspect, as many as fit across the block, with
    /// the final one clipped by the block edge.
    private func filmstrip(
        from start: Double, to end: Double, width: CGFloat, laneHeight: CGFloat
    ) -> some View {
        let inRange = thumbnails.filter { $0.seconds >= start && $0.seconds < end }
        // Very short clips can fall between sampled frames; fall back to the
        // nearest single thumbnail so a block is never blank.
        let candidates: [AppModel.Thumbnail] = inRange.isEmpty
            ? thumbnails
                .min { abs($0.seconds - start) < abs($1.seconds - start) }
                .map { [$0] } ?? []
            : inRange

        let cellWidth = max(24, laneHeight * 16 / 9)
        let cellCount = max(1, Int((width / cellWidth).rounded(.up)))
        // Spread the available frames evenly across the cells we can show.
        let picked: [AppModel.Thumbnail] = candidates.isEmpty ? [] : (0..<cellCount).map {
            candidates[$0 * candidates.count / cellCount]
        }

        return Group {
            if picked.isEmpty {
                Rectangle().fill(.quaternary)
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(picked.enumerated()), id: \.offset) { _, thumbnail in
                        Image(decorative: thumbnail.image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: cellWidth, height: laneHeight)
                            .clipped()
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
    }

    /// FCP-style solid blue audio band for a source time range.
    private func waveformBand(from start: Double, to end: Double, width: CGFloat) -> some View {
        Canvas { context, size in
            guard !levels.isEmpty, end > start else { return }
            let firstWindow = Int(start / windowDuration)
            let lastWindow = min(levels.count, Int(end / windowDuration))
            guard lastWindow > firstWindow else { return }

            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .color(Color(red: 0.13, green: 0.33, blue: 0.62))
            )

            let columns = max(1, Int(size.width))
            let span = lastWindow - firstWindow
            for column in 0..<columns {
                let from = firstWindow + column * span / columns
                let to = min(lastWindow, firstWindow + (column + 1) * span / columns)
                guard to > from else { continue }
                var peak: Float = -160
                for index in from..<to where levels[index] > peak {
                    peak = levels[index]
                }
                let normalized = CGFloat((max(-70, min(0, peak)) + 70) / 70)
                let barHeight = max(1, normalized * size.height * 0.92)
                context.fill(
                    Path(CGRect(
                        x: CGFloat(column),
                        y: (size.height - barHeight) / 2,
                        width: 1,
                        height: barHeight
                    )),
                    with: .color(Color(red: 0.45, green: 0.72, blue: 1.0))
                )
            }
        }
    }

    // MARK: - Playhead & scrubbing

    private func playhead(width: CGFloat, height: CGFloat) -> some View {
        Canvas { context, size in
            guard let playheadFrame, timelineDuration > 0 else { return }
            let seconds = frameRate.seconds(forFrames: playheadFrame)
            let x = size.width * seconds / timelineDuration
            var line = Path()
            line.move(to: CGPoint(x: x, y: 0))
            line.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(line, with: .color(.red), lineWidth: 1.5)
            context.fill(
                Path(CGRect(x: x - 4, y: 0, width: 8, height: 5)),
                with: .color(.red)
            )
        }
        .frame(width: width, height: height)
        .allowsHitTesting(false)
    }

    /// Invisible width-spanning anchors so the scroller can follow the playhead.
    private func scrollAnchors(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<40, id: \.self) { index in
                Color.clear.frame(width: width / 40).id(index)
            }
        }
        .allowsHitTesting(false)
    }

    private func seek(atX x: CGFloat, width: CGFloat) {
        guard timelineDuration > 0, width > 0 else { return }
        onSeek(min(max(0, x / width), 1) * timelineDuration)
    }
}
