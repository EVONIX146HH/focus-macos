import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Run from the repository root: swift Scripts/GenerateIcons.swift Focus/Resources
let destination = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Focus/Resources")
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [CGFloat(hex >> 16 & 255) / 255,
        CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, 1])!
}

func icon(size: Int, top: UInt32, bottom: UInt32, mark: UInt32) -> CGImage {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)
    let bounds = CGRect(x: 96, y: 96, width: 832, height: 832)
    let tile = CGPath(roundedRect: bounds, cornerWidth: 188, cornerHeight: 188, transform: nil)
    context.addPath(tile)
    context.clip()
    let gradient = CGGradient(colorsSpace: colorSpace, colors: [color(top), color(bottom)] as CFArray,
                              locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 96, y: 928), end: CGPoint(x: 928, y: 96), options: [])
    context.resetClip()
    context.addPath(tile)
    context.setStrokeColor(CGColor(gray: 1, alpha: 0.18))
    context.setLineWidth(4)
    context.strokePath()
    // Same 100 × 100 normalized Solar mark as LumaMark in the SwiftUI design system.
    let x = 266.0, y = 266.0, extent = 492.0
    func point(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
        CGPoint(x: x + a * extent, y: y + (1 - b) * extent)
    }
    let path = CGMutablePath()
    path.move(to: point(0.5, 0.05))
    path.addQuadCurve(to: point(0.95, 0.5), control: point(0.58, 0.4))
    path.addQuadCurve(to: point(0.5, 0.95), control: point(0.58, 0.6))
    path.addQuadCurve(to: point(0.05, 0.5), control: point(0.42, 0.6))
    path.addQuadCurve(to: point(0.5, 0.05), control: point(0.42, 0.4))
    path.closeSubpath()
    path.addEllipse(in: CGRect(x: x + extent * 0.73, y: y + extent * 0.73, width: extent * 0.10, height: extent * 0.10))
    context.addPath(path)
    context.setFillColor(color(mark))
    context.fillPath()
    return context.makeImage()!
}

let styles: [(String, UInt32, UInt32, UInt32)] = [
    ("Focus", 0xC87D5B, 0x4A2D48, 0xFFF0CD),
    ("Luma-Prism", 0x7067CA, 0x253656, 0xF0ECFF),
    ("Luma-Beam", 0x526879, 0x18272F, 0xD0F4FF)
]
let sizes = [("16x16",16),("16x16@2x",32),("32x32",32),("32x32@2x",64),("128x128",128),("128x128@2x",256),("256x256",256),("256x256@2x",512),("512x512",512),("512x512@2x",1024)]
let temp = FileManager.default.temporaryDirectory.appendingPathComponent("luma-icons-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: temp) }
for (name, top, bottom, mark) in styles {
    let iconset = temp.appendingPathComponent(name + ".iconset")
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    for (label, size) in sizes {
        let output = iconset.appendingPathComponent("icon_\(label).png")
        let encoder = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(encoder, icon(size: size, top: top, bottom: bottom, mark: mark), nil)
        guard CGImageDestinationFinalize(encoder) else { fatalError("Cannot write \(output)") }
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", iconset.path, "-o", destination.appendingPathComponent(name + ".icns").path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fatalError("iconutil failed for \(name)") }
}
