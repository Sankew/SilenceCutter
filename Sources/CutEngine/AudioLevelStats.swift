import Foundation

/// Distribution statistics over a clip's per-window RMS levels, used to
/// characterize a recording setup (noise floor vs. speech level) and derive
/// an adaptive silence threshold instead of assuming a fixed dBFS value.
public struct AudioLevelStats: Sendable {
    /// Sorted copy of the input levels.
    private let sorted: [Float]

    public init(windowLevels: [Float]) {
        self.sorted = windowLevels.sorted()
    }

    public var isEmpty: Bool { sorted.isEmpty }

    /// Level at the given percentile (0...100) of all analysis windows.
    public func percentile(_ p: Double) -> Float {
        guard !sorted.isEmpty else { return -160 }
        let position = (p / 100) * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = Int(position.rounded(.up))
        let fraction = Float(position - Double(lower))
        return sorted[lower] * (1 - fraction) + sorted[upper] * fraction
    }

    /// Estimated noise floor: the quiet mode of the distribution. The 15th
    /// percentile is robust for talking-head footage, where well over 15% of
    /// windows fall in pauses.
    public var noiseFloor: Float { percentile(15) }

    /// Estimated speech level: loud windows without letting outliers
    /// (bumps, claps) dominate.
    public var speechLevel: Float { percentile(85) }

    /// Adaptive silence threshold for this clip.
    ///
    /// Sits above the noise floor by a margin, but never at or above the
    /// midpoint between floor and speech — for hot noise floors (high camera
    /// gain feeding a quiet mic signal) the midpoint rule keeps quiet speech
    /// out of the "silence" class; for very clean floors the margin rule
    /// avoids an uselessly low threshold. Clamped to a sane dBFS range.
    public var suggestedThresholdDB: Float {
        let floor = noiseFloor
        let speech = speechLevel
        guard speech - floor > 6 else {
            // No usable dynamic separation (constant tone, or all silence):
            // fall back to a fixed default.
            return -35
        }
        let byMargin = floor + 8
        let midpoint = (floor + speech) / 2
        return max(-60, min(-15, min(byMargin, midpoint)))
    }
}
