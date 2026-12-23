#!/usr/bin/env swift
// Generates Artwork/AppIcon.png (1024×1024) without requiring Xcode.
import AppKit

let size = 1024
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
), let context = NSGraphicsContext(bitmapImageRep: rep) else {
    FileHandle.standardError.write(Data("Failed to create bitmap context\n".utf8))
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
let cg = context.cgContext

// Rounded-square macOS icon body.
let margin: CGFloat = 100
let body = CGRect(x: margin, y: margin, width: CGFloat(size) - margin * 2, height: CGFloat(size) - margin * 2)
let corner = body.width * 0.2237
cg.addPath(CGPath(roundedRect: body, cornerWidth: corner, cornerHeight: corner, transform: nil))
cg.clip()

let colors = [
    CGColor(red: 0.10, green: 0.36, blue: 0.86, alpha: 1.0),
    CGColor(red: 0.32, green: 0.66, blue: 0.98, alpha: 1.0),
] as CFArray
if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
    cg.drawLinearGradient(
        gradient,
        start: CGPoint(x: CGFloat(size) * 0.15, y: CGFloat(size) * 0.95),
        end: CGPoint(x: CGFloat(size) * 0.85, y: CGFloat(size) * 0.05),
        options: []
    )
}

// Subtle highlight disc behind the symbol.
cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
cg.fillEllipse(in: CGRect(x: 162, y: 162, width: 700, height: 700))

NSGraphicsContext.restoreGraphicsState()
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context

let symbolNames = ["wrench.and.screwdriver.fill", "hammer.fill", "cup.and.saucer.fill"]
if let symbolName = symbolNames.first(where: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }),
   let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
    let config = NSImage.SymbolConfiguration(pointSize: 420, weight: .semibold)
    if let configured = symbol.withSymbolConfiguration(config) {
        let tinted = NSImage(size: configured.size)
        tinted.lockFocus()
        NSColor.white.set()
        configured.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSRect(origin: .zero, size: configured.size).fill(using: .sourceAtop)
        tinted.unlockFocus()

        let target: CGFloat = 520
        let scale = min(target / configured.size.width, target / configured.size.height)
        let drawSize = NSSize(width: configured.size.width * scale, height: configured.size.height * scale)
        let origin = NSPoint(
            x: (CGFloat(size) - drawSize.width) / 2,
            y: (CGFloat(size) - drawSize.height) / 2 - 12
        )
        tinted.draw(in: NSRect(origin: origin, size: drawSize), from: .zero, operation: .sourceOver, fraction: 1.0)
    }
}

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("Failed to encode PNG\n".utf8))
    exit(1)
}
let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artwork/AppIcon.png")
try png.write(to: output)
print("Wrote \(output.path)")
