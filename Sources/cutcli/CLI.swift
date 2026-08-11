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
              --threshold <dB|auto> silence threshold in dBFS, or "auto" to
                                    derive it from the clip's own levels (default auto)
              --stats               print the clip's level distribution
              --preset <name>       gentle | balanced | aggressive (default balanced);
                                    sets min-silence/min-speech/padding as a bundle
              --min-silence <sec>   shortest silence worth cutting (default 0.6)
              --min-speech <sec>    shortest speech worth keeping (default 0.25)
              --pad-before <sec>    keep-padding before speech (default 0.15)
              --pad-after <sec>     keep-padding after speech (default 0.25)
              --wide-gamut          declare the project Rec. 2020 to match
                                    Wide Gamut HDR libraries (no import warning)
              --open                open the result in Final Cut Pro
              --transcribe          also transcribe (on-device Whisper) and
                                    print the word-level transcript
            """)
            return
        }

        let inputPath = arguments.removeFirst()
        let inputURL = URL(fileURLWithPath: inputPath)

        var outputURL = inputURL.deletingPathExtension().appendingPathExtension("fcpxml")
        var detectorParams = SilenceDetector.Parameters()
        var builderParams = CutListBuilder.Parameters()
        var openInFCP = false
        var adaptiveThreshold = true
        var showStats = false
        var wideGamut = false
        var transcribe = false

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
            case "--threshold":
                let raw = try value()
                if raw == "auto" {
                    adaptiveThreshold = true
                } else if let db = Float(raw) {
                    adaptiveThreshold = false
                    detectorParams.thresholdDB = db
                } else {
                    throw CLIError.missingValue(flag)
                }
            case "--stats": showStats = true
            case "--preset":
                switch try value() {
                case "gentle": builderParams = .gentle
                case "balanced": builderParams = .balanced
                case "aggressive": builderParams = .aggressive
                default: throw CLIError.missingValue(flag)
                }
            case "--min-silence": builderParams.minSilenceDuration = Double(try value()) ?? builderParams.minSilenceDuration
            case "--min-speech": builderParams.minSpeechDuration = Double(try value()) ?? builderParams.minSpeechDuration
            case "--pad-before": builderParams.padBefore = Double(try value()) ?? builderParams.padBefore
            case "--pad-after": builderParams.padAfter = Double(try value()) ?? builderParams.padAfter
            case "--open": openInFCP = true
            case "--wide-gamut": wideGamut = true
            case "--transcribe": transcribe = true
            default: throw CLIError.unknownFlag(flag)
            }
            index += 1
        }

        let engine = CutEngine(
            detector: SilenceDetector(parameters: detectorParams),
            builder: CutListBuilder(parameters: builderParams)
        )

        let started = Date()
        let result = try await engine.process(
            url: inputURL,
            adaptiveThreshold: adaptiveThreshold,
            wideGamutProject: wideGamut
        )
        let elapsed = Date().timeIntervalSince(started)

        guard !result.segments.isEmpty else {
            throw CLIError.nothingToExport
        }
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
        if showStats {
            let stats = result.stats
            print("levels:    p5 \(db(stats.percentile(5)))  p15 \(db(stats.percentile(15)))  p50 \(db(stats.percentile(50)))  p85 \(db(stats.percentile(85)))  p95 \(db(stats.percentile(95)))")
            print("           noise floor \(db(stats.noiseFloor)), speech \(db(stats.speechLevel)), suggested threshold \(db(stats.suggestedThresholdDB))")
        }
        print("threshold: \(db(result.appliedThresholdDB))\(adaptiveThreshold ? " (auto)" : "")")
        print("silences:  \(result.silences.count) detected, \(result.segments.count) segments kept")
        print("kept:      \(format(keptSeconds)) of \(format(sourceSeconds)) (cut \(format(sourceSeconds - keptSeconds)))")
        print("analysis:  \(String(format: "%.1f", elapsed))s")
        print("output:    \(outputURL.path)")

        if transcribe {
            let words = try await TranscriptionEngine().transcribe(
                url: inputURL,
                frameRate: result.clip.frameRate,
                progress: { print("…\($0)") }
            )
            print("transcript (\(words.count) words):")
            var line = ""
            for word in words {
                line += (line.isEmpty ? "" : " ") + word.text
                if line.count > 72 {
                    print("  \(line)")
                    line = ""
                }
            }
            if !line.isEmpty { print("  \(line)") }
        }

        if openInFCP {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = [outputURL.path]
            try process.run()
        }
    }

    static func db(_ value: Float) -> String {
        String(format: "%.1f dB", value)
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

enum CLIError: Error, CustomStringConvertible {
    case missingValue(String)
    case unknownFlag(String)
    case nothingToExport

    var description: String {
        switch self {
        case .missingValue(let flag): "missing value for \(flag)"
        case .unknownFlag(let flag): "unknown flag \(flag)"
        case .nothingToExport:
            "no speech segments found — nothing to export (the clip may be "
            + "entirely silent, or the threshold may be too high; try --stats)"
        }
    }
}
