# SilenceCutter

A Mac app that cuts the dead air out of talking-head footage and hands Final Cut Pro a timeline that is already edited.

Drop in a clip. SilenceCutter finds the silences, transcribes the audio on device, groups the words into sentences, notices when you shot the same line four times, and gives you a Final Cut–style timeline you can watch before you export. When it looks right, one button sends it to Final Cut Pro as FCPXML — no re-encoding, no copies, your original media untouched and every edit point still trimmable.

Final Cut Pro has no built-in silence removal and no plugin API that can cut a timeline, so tools like this work by generating FCPXML. SilenceCutter is free and open source, runs entirely offline, and has no account, subscription, or upload step.

## Features

- **Silence cutting** with an adaptive threshold derived from each clip's own noise floor, so it adjusts itself to your mic and gain staging instead of guessing.
- **Three cutting styles** — Gentle, Balanced, Aggressive — plus full manual control over threshold, minimum silence, minimum speech, and padding.
- **Text-based editing.** An on-device Whisper transcript, grouped into sentences with timecodes. Click a line to hear it, select lines, press Delete to cut them.
- **Retake detection.** When you repeat a line, the takes are grouped and only the last is kept. Click a take badge to keep a different one.
- **Edited preview.** Play the finished cut in the app, silences and rejected takes skipped, before anything reaches Final Cut.
- **Final Cut–style timeline** with a filmstrip and audio waveform per clip block, zoom up to 30×, and drag scrubbing.
- **Sony camera support.** Reads the `NonRealTimeMeta` sidecar XML that Alpha and FX bodies write, including the real start timecode Final Cut discards on XAVC S import.
- **Frame-exact output.** All timing is computed in integer frames and written as exact rational values, so Final Cut never rejects the import for landing off a frame boundary.
- **Everything on device.** Audio never leaves your Mac.

## Requirements

- Apple silicon Mac
- macOS 26 or later
- Final Cut Pro (to import the result — the app itself runs without it)
- ~1 GB of disk for the speech model, downloaded once on first transcription

## Install

Download the latest `SilenceCutter.zip` from [Releases](../../releases), unzip, and drag the app to `/Applications`.

The app is not notarized, so the first launch is blocked by Gatekeeper. Either open **System Settings → Privacy & Security** and click **Open Anyway**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/SilenceCutter.app
```

## Build from source

Building needs a Swift 6.1 or later toolchain and the macOS 26 SDK. Apple's Command Line Tools are enough; Xcode is only required to run the test suite, which uses the Swift Testing framework.

```bash
git clone https://github.com/Sankew/SilenceCutter.git
cd SilenceCutter
swift build -c release
```

To produce a signed `.app` bundle in `dist/`:

```bash
./Scripts/make-app.sh
```

The script signs with a Developer ID certificate if it finds one in your keychain and falls back to ad-hoc signing otherwise.

## Using the app

1. Drop a clip on the window, or press ⌘O.
2. Pick a cutting style. The timeline updates instantly — kept segments appear as clip blocks, the way they will in Final Cut.
3. Read the transcript on the right. Click a sentence to jump to it. Select sentences and press Delete to cut them; select a cut sentence and press Delete again to bring it back.
4. Press Space to play the edit. Switch to **Original** to hear the untouched take.
5. Press ⌘Return to send it to Final Cut Pro, or ⌘E to save the FCPXML somewhere.

Final Cut opens the file as a new project referencing your original media. Every cut is an ordinary edit point, so if a cut clips a word you can drag it back out.

### Keyboard

| Key | Action |
| --- | --- |
| Space | Play / pause |
| ↑ ↓ | Move through sentences |
| Delete | Cut or restore the selected sentences |
| ⌘Z | Undo the last transcript cut |
| ⌘O | Open a clip |
| ⌘E | Export FCPXML |
| ⌘Return | Send to Final Cut Pro |

## Command line

The same engine ships as a CLI:

```bash
swift run cutcli path/to/clip.mp4 --preset aggressive --open
```

```
usage: cutcli <clip.mp4> [options]
  -o <path>             output .fcpxml (default: next to input)
  --threshold <dB|auto> silence threshold in dBFS, or "auto" (default)
  --stats               print the clip's level distribution
  --preset <name>       gentle | balanced | aggressive
  --min-silence <sec>   shortest silence worth cutting
  --min-speech <sec>    shortest speech worth keeping
  --pad-before <sec>    keep-padding before speech
  --pad-after <sec>     keep-padding after speech
  --wide-gamut          declare the project Rec. 2020 for HDR libraries
  --transcribe          also transcribe and print the transcript
  --open                open the result in Final Cut Pro
```

## How it works

**Silence detection.** The audio track is read on its own — video is never decoded — and downmixed to mono float PCM, then measured as RMS in 20 ms windows with vDSP. A run of windows below the threshold is a silence.

Sony's XAVC S files store big-endian PCM, and `AVAssetReader` preserves the source byte order unless you ask it not to. Getting that wrong yields plausible-looking garbage rather than an error, so the output settings pin little-endian explicitly and a test using a big-endian AIFF guards it.

**Adaptive threshold.** A fixed dBFS threshold assumes a particular recording chain. Instead the level distribution of the clip is measured, the noise floor taken at the 15th percentile and speech at the 85th, and the threshold placed above the floor but never past the midpoint between the two.

**Cut list.** Silences shorter than the minimum are ignored, remaining speech ranges get padding, ranges that overlap after padding are merged, and every boundary is snapped outward to a whole frame. All of it is integer frame arithmetic.

**Transcription.** WhisperKit runs Whisper `large-v3-turbo` on the GPU through CoreML, with word timestamps and VAD chunking so long takes split on silence instead of mid-word. Weights download once into Application Support.

**Sentences and retakes.** Words are grouped into sentences on terminal punctuation, on pauses longer than 0.8 s (which catches an abandoned take that never got a full stop), and on a length cap. Adjacent sentences are compared by token overlap; a run of similar ones is a set of takes of the same line.

**Export.** The FCPXML declares the asset zero-based and expresses every cut as an offset into the file, matching how Final Cut timestamps these clips itself. Camera timecode never enters the document, so the two cannot disagree — which is the usual cause of offline media and out-of-sync cuts in Sony XML round-trips. Times are written as exact rationals such as `1001/30000s`.

## Known limitations

- **Retakes are only grouped when they are adjacent.** If a take begins with a false start that Whisper punctuates as its own sentence, the run is broken and the later takes are not grouped with the earlier ones. They are still all there in the transcript to select and delete by hand; nothing is cut that shouldn't be. Erring toward under-grouping is deliberate — the cost of a missed group is one extra selection, the cost of a wrong group is losing a take you wanted.
- **One clip at a time.** No batch processing across a folder yet.
- **The first transcription downloads about 1 GB** of model weights and takes a few minutes on a normal connection. Every run after that is local and fast.
- **Not notarized.** Without an Apple Developer Program membership the build can only be ad-hoc signed, so first launch needs the Gatekeeper step above.

## Project layout

```
Sources/
  CutEngine/          Analysis and FCPXML generation, no UI
    SilenceDetector   Audio reading and RMS level analysis
    AudioLevelStats   Level distribution and adaptive threshold
    CutListBuilder    Silences to frame-snapped keep segments
    Transcription     WhisperKit transcription with word timing
    SentenceGrouper   Words to sentences
    RetakeDetector    Repeated-line grouping
    EditTimeline      Source and edited frame mapping
    SonyMetadata      NonRealTimeMeta sidecar parsing
    FCPXMLExporter    FCPXML 1.13 output
    FrameRate         Exact rational frame arithmetic
  SilenceCutterApp/   SwiftUI app
  cutcli/             Command line front end
Tests/CutEngineTests/ Engine tests, including real camera sidecar fixtures
```

The engine has no UI dependencies and can be used on its own:

```swift
let engine = CutEngine()
let result = try await engine.process(url: clipURL, adaptiveThreshold: true)
try result.fcpxml.write(to: outputURL, atomically: true, encoding: .utf8)
```

## Tests

```bash
swift test
```

Needs Xcode installed — the tests use the Swift Testing framework, which the standalone Command Line Tools do not ship.

Covers frame-boundary arithmetic across 23.976 / 25 / 29.97 / 59.94 / 119.88 fps, cut list construction, sentence grouping, retake detection, timeline mapping, FCPXML output against golden strings, and Sony timecode decoding checked against real camera files.

## Contributing

Issues and pull requests are welcome. Useful things to know:

- `CutEngine` should stay free of UI imports.
- Timeline arithmetic goes through `FrameRate` in integer frames. Floating-point seconds drift and produce FCPXML that Final Cut rejects.
- New export behaviour deserves a golden-string test; new camera or format handling deserves a fixture.

If you have footage from a camera that mishandles round-tripping, a short sample and its sidecar file are the most useful thing you can contribute.

## Credits

- [WhisperKit](https://github.com/argmaxinc/WhisperKit) by Argmax (MIT) — on-device Whisper for Apple platforms.
- [Whisper](https://github.com/openai/whisper) by OpenAI (MIT) — the speech recognition models.
- [CommandPost](https://github.com/CommandPost/CommandPost) (MIT) — its Sony Timecode toolbox documented how the `LtcChangeTable` BCD values decode.
- [fcp.cafe](https://fcp.cafe) — the reference for FCPXML behaviour and Final Cut developer material.

## License

MIT. See [LICENSE](LICENSE).
