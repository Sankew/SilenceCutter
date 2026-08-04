import CutEngine
import Foundation

@main
struct CLI {
    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("error: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() async throws {
        var arguments = Array(CommandLine.arguments.dropFirst())
        guard !arguments.isEmpty, arguments != ["--help"] else {
            print("""
            usage: cutcli <clip.mp4> [options]
              -o <path>             output .fcpxml (default: next to input)
              --threshold <dB>      silence threshold in dBFS (default -35)
              --min-silence <sec>   shortest silence worth cutting (default 0.6)
              --min-speech <sec>    shortest speech worth keeping (default 0.25)
              --pad-before <sec>    keep-padding before speech (default 0.15)
              --pad-after <sec>     keep-padding after speech (default 0.25)
              --open                open the result in Final Cut Pro
            """)
            return
        }

        let inputPath = arguments.removeFirst()
        let inputURL = URL(fileURLWithPath: inputPath)

        var outputURL = inputURL.deletingPathExtension().appendingPathExtension("fcpxml")
        var detectorParams = SilenceDetector.Parameters()
        var builderParams = CutListBuilder.Parameters()
        var openInFCP = false

        var index = 0
        while index < arguments.count {
            let flag = arguments[index]
            func value() throws -> String {
                index += 1
                guard index < arguments.count else {
                    throw CLIError.missingValue(flag)
                }
                return arguments[index]
            }
            switch flag {
            case "-o": outputURL = URL(fileURLWithPath: try value())
            case "--threshold": detectorParams.thresholdDB = Float(try value()) ?? detectorParams.thresholdDB
            case "--min-silence": builderParams.minSilenceDuration = Double(try value()) ?? builderParams.minSilenceDuration
            case "--min-speech": builderParams.minSpeechDuration = Double(try value()) ?? builderParams.minSpeechDuration
            case "--pad-before": builderParams.padBefore = Double(try value()) ?? builderParams.padBefore
            case "--pad-after": builderParams.padAfter = Double(try value()) ?? builderParams.padAfter
            case "--open": openInFCP = true
            default: throw CLIError.unknownFlag(flag)
            }
            index += 1
        }

        let engine = CutEngine(
            detector: SilenceDetector(parameters: detectorParams),
            builder: CutListBuilder(parameters: builderParams)
        )

        let started = Date()
        let result = try await engine.process(url: inputURL)
        let elapsed = Date().timeIntervalSince(started)

        try result.fcpxml.write(to: outputURL, atomically: true, encoding: .utf8)

        let clip = result.clip
        let rate = clip.frameRate
        let sourceSeconds = rate.seconds(forFrames: clip.totalFrames)
        let keptFrames = result.segments.reduce(0) { $0 + $1.frameCount }
        let keptSeconds = rate.seconds(forFrames: keptFrames)

        print("clip:      \(clip.name) — \(clip.width)x\(clip.height) @ \(String(format: "%.3f", rate.fps)) fps, \(format(sourceSeconds))")
        if let sony = result.sonyMetadata {
            let tc = sony.startTimecode.map(String.init(describing:)) ?? "n/a"
            print("sony:      \(sony.deviceModelName ?? "unknown model"), start TC \(tc) (sidecar found; output stays zero-based)")
        }
        print("silences:  \(result.silences.count) detected, \(result.segments.count) segments kept")
        print("kept:      \(format(keptSeconds)) of \(format(sourceSeconds)) (cut \(format(sourceSeconds - keptSeconds)))")
        print("analysis:  \(String(format: "%.1f", elapsed))s")
        print("output:    \(outputURL.path)")

        if openInFCP {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = [outputURL.path]
            try process.run()
        }
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

enum CLIError: Error, CustomStringConvertible {
    case missingValue(String)
    case unknownFlag(String)

    var description: String {
        switch self {
        case .missingValue(let flag): "missing value for \(flag)"
        case .unknownFlag(let flag): "unknown flag \(flag)"
        }
    }
}
