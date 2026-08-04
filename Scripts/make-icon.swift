// Renders AppIcon.png (1024x1024): a macOS-style rounded square with a
// waveform interrupted by a cut gap. Run via make-app.sh.
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

// Canvas margin (macOS icons leave ~10% transparent border).
let inset: CGFloat = size * 0.09
let rect = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let radius = rect.width * 0.2237
let squircle = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

// Background gradient: deep indigo to violet.
let gradient = NSGradient(
    starting: NSColor(calibratedRed: 0.16, green: 0.10, blue: 0.42, alpha: 1),
    ending: NSColor(calibratedRed: 0.48, green: 0.20, blue: 0.78, alpha: 1)
)!
gradient.draw(in: squircle, angle: 90)

// Waveform bars with a gap in the middle (the "cut"). Heights as fractions
// of the content height, mirrored around the vertical center.
let heights: [CGFloat] = [
    0.22, 0.38, 0.58, 0.44, 0.72, 0.55, 0.30,   // left group
    -1,                                          // the cut gap
    0.30, 0.62, 0.48, 0.70, 0.42, 0.56, 0.24,   // right group
]
let barAreaWidth = rect.width * 0.72
let barSlot = barAreaWidth / CGFloat(heights.count)
let barWidth = barSlot * 0.55
let startX = rect.midX - barAreaWidth / 2
NSColor.white.setFill()
for (index, fraction) in heights.enumerated() {
    guard fraction > 0 else { continue }
    let barHeight = rect.height * 0.55 * fraction
    let x = startX + CGFloat(index) * barSlot + (barSlot - barWidth) / 2
    NSBezierPath(
        roundedRect: NSRect(
            x: x, y: rect.midY - barHeight / 2,
            width: barWidth, height: barHeight
        ),
        xRadius: barWidth / 2, yRadius: barWidth / 2
    ).fill()
}

// Dashed cut line through the gap.
let gapIndex = heights.firstIndex(of: -1)!
let gapX = startX + (CGFloat(gapIndex) + 0.5) * barSlot
let dash = NSBezierPath()
dash.move(to: NSPoint(x: gapX, y: rect.midY - rect.height * 0.34))
dash.line(to: NSPoint(x: gapX, y: rect.midY + rect.height * 0.34))
dash.lineWidth = size * 0.014
dash.setLineDash([size * 0.035, size * 0.028], count: 2, phase: 0)
NSColor.white.withAlphaComponent(0.85).setStroke()
dash.stroke()

image.unlockFocus()

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let tiff = image.tiffRepresentation!
let bitmap = NSBitmapImageRep(data: tiff)!
try! bitmap.representation(using: .png, properties: [:])!.write(to: output)
print("wrote \(output.path)")
