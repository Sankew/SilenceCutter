# Contributing

Thanks for taking a look. Bug reports, footage samples, and pull requests are all welcome.

## Getting set up

```bash
git clone https://github.com/YOUR_USERNAME/SilenceCutter.git
cd SilenceCutter
swift build
swift test
```

Run the app during development with `swift run SilenceCutterApp`, or build a proper bundle with `./Scripts/make-app.sh`.

## Ground rules for the code

**Timing is integer frames.** Every position and duration goes through `FrameRate` and is emitted as an exact rational such as `1001/30000s`. Final Cut rejects an import outright if a time is not a whole multiple of the frame duration, and floating-point seconds drift on long clips. If you find yourself writing `Double` seconds into an export path, convert to frames first.

**`CutEngine` stays UI-free.** It imports AVFoundation and Accelerate, not SwiftUI or AppKit. The app and the CLI are both thin layers over it, and keeping it that way is what lets other people reuse it.

**Derived state in the app is cached, not computed on access.** `AppModel.recompute()` rebuilds the pipeline when inputs change. Adding a computed property that walks the whole transcript or every analysis window will be read once per row while SwiftUI renders, which gets expensive fast on a long clip.

**Match the surrounding style.** No enforced formatter; follow what is already there.

## Tests

`swift test` should pass before you open a pull request.

- Export changes want a golden-string test in `FCPXMLExporterTests`.
- Cut logic changes want a case in `CutListBuilderTests`.
- Camera or container handling wants a fixture. `Tests/CutEngineTests/Fixtures` holds real sidecar files; a synthesized media file is fine when the point is a decoding behaviour, as in the big-endian AIFF used to guard PCM byte order.

## Reporting a problem

For a bad cut or a failed Final Cut import, the useful details are: camera and recording format, frame rate, macOS and Final Cut versions, and what the app showed versus what Final Cut did. Attaching the generated `.fcpxml` helps a lot — it is a small text file and it captures the exact output.

If a camera's files import wrongly, a short clip plus any sidecar file it was recorded with is the single most useful thing to attach, since format handling is hard to fix without a real sample.
