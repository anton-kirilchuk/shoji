// Draws the Shoji app icon and writes Resources/Shoji.icns.
// The icon is four rectangles — a shoji lattice with one lit pane — so it is
// generated from code instead of being committed as a binary blob.
//
//   swift tools/makeicon.swift

import AppKit
import Foundation

let paper = NSColor(srgbRed: 0.969, green: 0.945, blue: 0.890, alpha: 1)
let wood  = NSColor(srgbRed: 0.137, green: 0.122, blue: 0.125, alpha: 1)
let lit   = NSColor(srgbRed: 0.957, green: 0.439, blue: 0.373, alpha: 1)

/// One square icon of the given side, in pixels.
func draw(_ side: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(side)
    let u = s / 256                      // design grid: 256 x 256
    let inset = 10 * u                   // macOS icons leave a margin
    let box = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)

    // paper panel with rounded corners
    let panel = NSBezierPath(roundedRect: box, xRadius: 52 * u, yRadius: 52 * u)
    paper.setFill()
    panel.fill()

    // everything else is clipped to the panel
    NSGraphicsContext.saveGraphicsState()
    panel.addClip()

    // the lit pane
    lit.setFill()
    NSRect(x: 120 * u, y: 90 * u, width: 136 * u, height: 68 * u).fill()

    // the lattice
    wood.setFill()
    NSRect(x: 0, y: 70 * u,  width: s, height: 20 * u).fill()
    NSRect(x: 0, y: 158 * u, width: s, height: 20 * u).fill()
    NSRect(x: 100 * u, y: 0, width: 20 * u, height: s).fill()

    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let iconset = root.appendingPathComponent("build/Shoji.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)

// the sizes iconutil expects
let plan: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, side) in plan {
    guard let png = draw(side).representation(using: .png, properties: [:]) else { continue }
    try png.write(to: iconset.appendingPathComponent("\(name).png"))
}

try? fm.createDirectory(at: root.appendingPathComponent("Resources"), withIntermediateDirectories: true)
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/Shoji.icns").path]
try task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "icon written: Resources/Shoji.icns" : "iconutil failed")
