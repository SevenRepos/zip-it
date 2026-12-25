import AppKit
import CoreGraphics

// Generates the 1024 app icon at build time so no binary lives in the repo.
// Seven gradient, white zipper teeth down the middle, bold 7.
let size = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

let colors = [
    NSColor(red: 0.0, green: 0.48, blue: 1.0, alpha: 1).cgColor,
    NSColor(red: 0.55, green: 0.2, blue: 0.95, alpha: 1).cgColor
]
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: colors as CFArray, locations: [0, 1])!
let ctx = NSGraphicsContext.current!.cgContext
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size),
                       end: CGPoint(x: size, y: 0), options: [])

// Zipper teeth
NSColor.white.withAlphaComponent(0.9).setFill()
let toothW: CGFloat = 46, toothH: CGFloat = 26, gap: CGFloat = 22
var y: CGFloat = 60
while y < CGFloat(size) - 60 {
    NSBezierPath(roundedRect: NSRect(x: CGFloat(size)/2 - toothW - 8, y: y, width: toothW, height: toothH),
                 xRadius: 8, yRadius: 8).fill()
    NSBezierPath(roundedRect: NSRect(x: CGFloat(size)/2 + 8, y: y + (toothH + gap)/2, width: toothW, height: toothH),
                 xRadius: 8, yRadius: 8).fill()
    y += toothH + gap
}

// Zipper pull
NSColor.white.setFill()
NSBezierPath(roundedRect: NSRect(x: CGFloat(size)/2 - 55, y: CGFloat(size) - 300, width: 110, height: 170),
             xRadius: 36, yRadius: 36).fill()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("icon render failed")
}
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
try png.write(to: URL(fileURLWithPath: out))
print("icon written to \(out)")
