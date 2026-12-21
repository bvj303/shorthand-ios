#!/usr/bin/env swift
// Draws the app icon: a voice level settling into a text cursor.
// Usage: swift scripts/render-icon.swift App/Assets.xcassets/AppIcon.appiconset/icon.png
import AppKit

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
// No alpha channel: App Store Connect rejects icons that have one.
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let colors = [CGColor(srgbRed: 0.16, green: 0.52, blue: 1, alpha: 1), CGColor(srgbRed: 0.02, green: 0.27, blue: 0.80, alpha: 1)]
context.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!,
                           start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])

func bar(x: CGFloat, height: CGFloat, width: CGFloat) {
    let rect = CGRect(x: x - width / 2, y: 512 - height / 2, width: width, height: height)
    context.addPath(CGPath(roundedRect: rect, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
    context.fillPath()
}
context.setFillColor(.white)
for (index, height) in [150, 330, 500, 270, 130].enumerated() {
    bar(x: 232 + CGFloat(index) * 112, height: CGFloat(height), width: 60)
}
context.setFillColor(CGColor(srgbRed: 1, green: 0.80, blue: 0.25, alpha: 1))
bar(x: 804, height: 500, width: 36)

let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
