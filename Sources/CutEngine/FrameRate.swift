import CoreMedia
import Foundation

/// An exact video frame rate expressed as a rational number of frames per second,
/// e.g. 30000/1001 for 29.97p. All timeline math in CutEngine is done in integer
/// frame counts against one of these, never in floating-point seconds, so that
/// every emitted FCPXML time is exactly on a frame boundary.
public struct FrameRate: Hashable, Sendable {
    /// Frames per second numerator (e.g. 30000).
    public let fpsNumerator: Int
    /// Frames per second denominator (e.g. 1001).
    public let fpsDenominator: Int

    public init(fpsNumerator: Int, fpsDenominator: Int) {
        self.fpsNumerator = fpsNumerator
        self.fpsDenominator = fpsDenominator
    }

    public static let fps23_976 = FrameRate(fpsNumerator: 24000, fpsDenominator: 1001)
    public static let fps24 = FrameRate(fpsNumerator: 24, fpsDenominator: 1)
    public static let fps25 = FrameRate(fpsNumerator: 25, fpsDenominator: 1)
    public static let fps29_97 = FrameRate(fpsNumerator: 30000, fpsDenominator: 1001)
    public static let fps30 = FrameRate(fpsNumerator: 30, fpsDenominator: 1)
    public static let fps50 = FrameRate(fpsNumerator: 50, fpsDenominator: 1)
    public static let fps59_94 = FrameRate(fpsNumerator: 60000, fpsDenominator: 1001)
    public static let fps60 = FrameRate(fpsNumerator: 60, fpsDenominator: 1)
    public static let fps119_88 = FrameRate(fpsNumerator: 120000, fpsDenominator: 1001)

    public var fps: Double {
        Double(fpsNumerator) / Double(fpsDenominator)
    }

    /// FCPXML frameDuration attribute value, e.g. "1001/30000s".
    public var frameDurationString: String {
        rationalTime(forFrames: 1)
    }

    /// FCPXML rational time string for a whole number of frames, e.g. "300300/30000s".
    /// FCP requires times to be integer multiples of the frame duration; expressing
    /// them as (frames * denominator)/numerator guarantees that by construction.
    public func rationalTime(forFrames frames: Int) -> String {
        if frames == 0 {
            return "0s"
        }
        if fpsDenominator == 1 {
            // Integer rates reduce cleanly: N frames at 25fps -> "N/25s", except
            // whole seconds which read better as plain "Ns".
            if frames % fpsNumerator == 0 {
                return "\(frames / fpsNumerator)s"
            }
            return "\(frames)/\(fpsNumerator)s"
        }
        return "\(frames * fpsDenominator)/\(fpsNumerator)s"
    }

    /// Nearest frame index at or before the given time in seconds.
    public func frameFloor(seconds: Double) -> Int {
        Int((seconds * fps).rounded(.down))
    }

    /// Nearest frame index at or after the given time in seconds.
    public func frameCeil(seconds: Double) -> Int {
        Int((seconds * fps).rounded(.up))
    }

    public func seconds(forFrames frames: Int) -> Double {
        Double(frames) / fps
    }

    /// Exact CMTime for a frame count (value = frames x fps denominator over
    /// timescale = fps numerator), losslessly on the frame grid.
    public func cmTime(forFrames frames: Int) -> CMTime {
        CMTime(value: Int64(frames * fpsDenominator), timescale: Int32(fpsNumerator))
    }

    /// Matches a measured frame duration (as a rational) to a known exact rate,
    /// tolerating the tiny imprecision AVFoundation sometimes reports.
    public static func closestKnown(toFPS measured: Double) -> FrameRate? {
        let known: [FrameRate] = [
            .fps23_976, .fps24, .fps25, .fps29_97, .fps30,
            .fps50, .fps59_94, .fps60, .fps119_88,
        ]
        return known.min { abs($0.fps - measured) < abs($1.fps - measured) }
            .flatMap { abs($0.fps - measured) < 0.05 ? $0 : nil }
    }
}
