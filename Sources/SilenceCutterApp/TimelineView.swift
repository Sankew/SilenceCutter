import CutEngine
import SwiftUI

/// FCP-style timeline: a video filmstrip with the audio waveform beneath it,
/// sharing one playhead and one click-to-seek surface. Cut regions are dimmed
/// on the filmstrip and the waveform alike, so you judge edits by picture and
/// sound together.
struct TimelineView: View {
    var thumbnails: [CGImage]
    var levels: [Float]
    var windowDuration: Double
    var thresholdDB: Float
    var segments: [CutListBuilder.Segment]
    var frameRate: FrameRate
    var totalDuration: Double
    var playheadFrame: Int?
    var onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 1) {
                filmstrip(width: geometry.size.width)
                    .frame(height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                WaveformView(
                    levels: levels,
                    windowDuration: windowDuration,
                    thresholdDB: thresholdDB,
                    segments: segments,
                    frameRate: frameRate,
                    totalDuration: totalDuration,
                    playheadFrame: nil,  // drawn once, across both, below
                    onSeek: nil
                )
            }
            .overlay {
                overlayCanvas
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { value in
                    guard totalDuration > 0, geometry.size.width > 0 else { return }
                    let fraction = min(max(0, value.location.x / geometry.size.width), 1)
                    onSeek(fraction * totalDuration)
                }
            )
        }
    }

    private func filmstrip(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            if thumbnails.isEmpty {
                Rectangle()
                    .fill(.quaternary)
                    .overlay {
                        ProgressView().controlSize(.small)
                    }
            } else {
                ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, cgImage in
                    Image(decorative: cgImage, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(
                            width: width / CGFloat(thumbnails.count),
                            height: 56
                        )
                        .clipped()
                }
            }
        }
    }

    /// Dims cut regions and draws the shared playhead across the full height.
    private var overlayCanvas: some View {
        Canvas { context, size in
            guard totalDuration > 0 else { return }

            // Cut regions = the inverse of kept segments.
            var cursor = 0.0
            var cuts: [(Double, Double)] = []
            for segment in segments {
                let start = frameRate.seconds(forFrames: segment.startFrame)
                let end = frameRate.seconds(forFrames: segment.startFrame + segment.frameCount)
                if start > cursor {
                    cuts.append((cursor, start))
                }
                cursor = end
            }
            if cursor < totalDuration {
                cuts.append((cursor, totalDuration))
            }
            for (start, end) in cuts {
                let x0 = size.width * start / totalDuration
                let x1 = size.width * end / totalDuration
                context.fill(
                    Path(CGRect(x: x0, y: 0, width: x1 - x0, height: size.height)),
                    with: .color(.black.opacity(0.55))
                )
            }

            if let playheadFrame {
                let time = frameRate.seconds(forFrames: playheadFrame)
                let x = size.width * time / totalDuration
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(line, with: .color(.red), lineWidth: 1.5)
            }
        }
        .allowsHitTesting(false)
    }
}
