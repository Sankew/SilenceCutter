import CutEngine
import SwiftUI

/// Waveform rendered from per-window RMS levels, with cut regions dimmed,
/// kept regions tinted, and the active threshold drawn as a horizontal line.
struct WaveformView: View {
    var levels: [Float]
    var windowDuration: Double
    var thresholdDB: Float
    var segments: [CutListBuilder.Segment]
    var frameRate: FrameRate
    var totalDuration: Double
    var playheadFrame: Int?
    var onSeek: ((Double) -> Void)?

    /// Maps dBFS to 0...1 height (floor at -80 dB).
    private func height(forDB db: Float) -> CGFloat {
        let clamped = max(-80, min(0, db))
        return CGFloat((clamped + 80) / 80)
    }

    var body: some View {
        if let onSeek {
            GeometryReader { geometry in
                canvas
                    .contentShape(Rectangle())
                    .gesture(
                        SpatialTapGesture().onEnded { value in
                            guard totalDuration > 0, geometry.size.width > 0 else { return }
                            let fraction = min(max(0, value.location.x / geometry.size.width), 1)
                            onSeek(fraction * totalDuration)
                        }
                    )
            }
        } else {
            // Embedded in TimelineView, which owns the shared seek surface.
            canvas
        }
    }

    private var canvas: some View {
        Canvas { context, size in
            guard !levels.isEmpty, totalDuration > 0 else { return }

            let keptRanges: [ClosedRange<Double>] = segments.map {
                let start = frameRate.seconds(forFrames: $0.startFrame)
                let end = frameRate.seconds(forFrames: $0.startFrame + $0.frameCount)
                return start...end
            }

            // Kept-region background tint.
            for range in keptRanges {
                let x0 = size.width * range.lowerBound / totalDuration
                let x1 = size.width * range.upperBound / totalDuration
                context.fill(
                    Path(CGRect(x: x0, y: 0, width: x1 - x0, height: size.height)),
                    with: .color(.accentColor.opacity(0.12))
                )
            }

            // One bar per pixel column: max level of the windows it covers.
            let columns = Int(size.width)
            let windowsPerColumn = max(1, levels.count / max(1, columns))
            for column in 0..<columns {
                let start = column * levels.count / max(1, columns)
                let end = min(levels.count, start + windowsPerColumn)
                guard start < end else { continue }
                var peak: Float = -160
                for index in start..<end where levels[index] > peak {
                    peak = levels[index]
                }
                let barHeight = max(1, height(forDB: peak) * size.height)
                let x = CGFloat(column)
                let time = (Double(start) + Double(end - start) / 2) * windowDuration
                let isKept = keptRanges.contains { $0.contains(time) }
                context.fill(
                    Path(CGRect(
                        x: x, y: (size.height - barHeight) / 2,
                        width: 1, height: barHeight
                    )),
                    with: .color(isKept ? .accentColor : .secondary.opacity(0.35))
                )
            }

            // Threshold line, mirrored above/below center like the bars.
            let thresholdHeight = height(forDB: thresholdDB) * size.height
            for y in [
                (size.height - thresholdHeight) / 2,
                (size.height + thresholdHeight) / 2,
            ] {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(.orange.opacity(0.7)), style: .init(dash: [4, 3]))
            }

            // Playhead.
            if let playheadFrame {
                let time = frameRate.seconds(forFrames: playheadFrame)
                let x = size.width * time / totalDuration
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(line, with: .color(.red), lineWidth: 1.5)
            }
        }
        .accessibilityLabel("Audio waveform with kept segments highlighted")
    }
}
