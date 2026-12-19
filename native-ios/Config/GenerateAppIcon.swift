import AppKit
import Foundation

let output = CommandLine.arguments.dropFirst().first ?? "native-ios/Sources/MiMusic/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
let size = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
guard let context = NSGraphicsContext.current?.cgContext else {
    fatalError("Unable to create icon graphics context")
}
context.setAllowsAntialiasing(true)
context.setShouldAntialias(true)

let bounds = CGRect(x: 0, y: 0, width: size, height: size)
let background = NSGradient(colors: [
    NSColor(calibratedRed: 0.10, green: 0.08, blue: 0.24, alpha: 1),
    NSColor(calibratedRed: 0.22, green: 0.13, blue: 0.43, alpha: 1),
    NSColor(calibratedRed: 0.04, green: 0.08, blue: 0.18, alpha: 1)
])!
background.draw(in: NSBezierPath(rect: bounds), angle: -35)

let glow = NSBezierPath(ovalIn: CGRect(x: 185, y: 190, width: 660, height: 660))
NSColor(calibratedRed: 0.48, green: 0.27, blue: 0.95, alpha: 0.16).setFill()
glow.fill()

// A clean, custom M-shaped audio mark.
let mark = NSBezierPath()
mark.lineCapStyle = .round
mark.lineJoinStyle = .round
mark.lineWidth = 66
mark.move(to: NSPoint(x: 235, y: 350))
mark.line(to: NSPoint(x: 235, y: 675))
mark.curve(to: NSPoint(x: 512, y: 505), controlPoint1: NSPoint(x: 335, y: 790), controlPoint2: NSPoint(x: 425, y: 790))
mark.curve(to: NSPoint(x: 789, y: 675), controlPoint1: NSPoint(x: 599, y: 220), controlPoint2: NSPoint(x: 689, y: 220))
mark.line(to: NSPoint(x: 789, y: 350))
let markGradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.88, green: 0.82, blue: 1.0, alpha: 1),
    NSColor(calibratedRed: 0.50, green: 0.75, blue: 1.0, alpha: 1)
])!
markGradient.draw(in: mark, angle: 90)

// Small waveform accent below the monogram.
let wave = NSBezierPath()
wave.lineCapStyle = .round
wave.lineWidth = 24
let heights: [CGFloat] = [38, 72, 112, 72, 38]
for (index, height) in heights.enumerated() {
    let x = CGFloat(402 + index * 55)
    wave.move(to: NSPoint(x: x, y: 260 - height / 2))
    wave.line(to: NSPoint(x: x, y: 260 + height / 2))
}
NSColor(calibratedRed: 0.76, green: 0.68, blue: 1.0, alpha: 0.92).setStroke()
wave.stroke()

image.unlockFocus()
guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Unable to encode app icon")
}
let url = URL(fileURLWithPath: output)
try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
try png.write(to: url)
print("Generated app icon at \(output)")
