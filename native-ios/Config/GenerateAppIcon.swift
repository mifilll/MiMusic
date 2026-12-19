import AppKit
import Foundation

let sourcePath = CommandLine.arguments.dropFirst().first ?? "apple-touch-icon.png"
let outputPath = CommandLine.arguments.dropFirst(2).first ?? "native-ios/Sources/MiMusic/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
let size = 1024

guard let source = NSImage(contentsOfFile: sourcePath) else {
    fatalError("Unable to load app icon source at \(sourcePath)")
}

let canvas = NSImage(size: NSSize(width: size, height: size))
canvas.lockFocus()
NSColor.black.setFill()
NSBezierPath(rect: CGRect(x: 0, y: 0, width: size, height: size)).fill()
source.draw(
    in: CGRect(x: 0, y: 0, width: size, height: size),
    from: .zero,
    operation: .sourceOver,
    fraction: 1,
    respectFlipped: false,
    hints: [.interpolation: NSImageInterpolation.high]
)
canvas.unlockFocus()

guard let tiff = canvas.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Unable to encode app icon")
}

let outputURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
try png.write(to: outputURL)
print("Generated MiMusic app icon from \(sourcePath) at \(outputPath)")
