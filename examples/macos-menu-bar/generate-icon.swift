import AppKit
import CoreGraphics
import Foundation

// Renders a macOS HIG-compliant squircle AppIcon.iconset using CoreGraphics.
private func makeIconImage(pixelSize: Int) -> CGImage {
    let s = CGFloat(pixelSize)
    let scale = s / 1024.0
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Unable to create bitmap context")
    }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Work in 1024x1024 coordinate space (origin bottom-left).
    ctx.scaleBy(x: scale, y: scale)

    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tileRadius: CGFloat = 185
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil)

    // 1. Subtle drop shadow for the macOS app tile.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 26, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
    ctx.addPath(tilePath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.14, blue: 0.28, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clipped tile background gradient + ambient dual-agent glows.
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.15, green: 0.29, blue: 0.58, alpha: 1),
        CGColor(red: 0.10, green: 0.18, blue: 0.37, alpha: 1),
        CGColor(red: 0.06, green: 0.11, blue: 0.23, alpha: 1),
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: 512, y: 924),
            end: CGPoint(x: 512, y: 100),
            options: []
        )
    }

    // Soft indigo-violet ambient glow (top-left, Antigravity accent).
    let leftGlowColors = [
        CGColor(red: 0.34, green: 0.42, blue: 0.98, alpha: 0.36),
        CGColor(red: 0.34, green: 0.42, blue: 0.98, alpha: 0.0),
    ] as CFArray
    if let leftGlow = CGGradient(colorsSpace: colorSpace, colors: leftGlowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            leftGlow,
            startCenter: CGPoint(x: 240, y: 800),
            startRadius: 0,
            endCenter: CGPoint(x: 240, y: 800),
            endRadius: 460,
            options: [.drawsBeforeStartLocation]
        )
    }

    // Soft teal ambient glow (bottom-right, Codex accent).
    let rightGlowColors = [
        CGColor(red: 0.07, green: 0.68, blue: 0.60, alpha: 0.34),
        CGColor(red: 0.07, green: 0.68, blue: 0.60, alpha: 0.0),
    ] as CFArray
    if let rightGlow = CGGradient(colorsSpace: colorSpace, colors: rightGlowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            rightGlow,
            startCenter: CGPoint(x: 800, y: 230),
            startRadius: 0,
            endCenter: CGPoint(x: 800, y: 230),
            endRadius: 460,
            options: [.drawsBeforeStartLocation]
        )
    }

    // Subtle top rim sheen.
    let sheenRect = CGRect(x: 100, y: 540, width: 824, height: 384)
    let sheenColors = [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.11),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0),
    ] as CFArray
    if let sheenGrad = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            sheenGrad,
            start: CGPoint(x: 512, y: sheenRect.maxY),
            end: CGPoint(x: 512, y: sheenRect.minY),
            options: []
        )
    }

    // 3. Centered envelope body with soft elevation shadow.
    let envRect = CGRect(x: 226, y: 318, width: 572, height: 388)
    let envRadius: CGFloat = 52
    let envPath = CGPath(roundedRect: envRect, cornerWidth: envRadius, cornerHeight: envRadius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 32, color: CGColor(red: 0.02, green: 0.05, blue: 0.14, alpha: 0.48))
    ctx.addPath(envPath)
    ctx.setFillColor(CGColor(red: 0.96, green: 0.98, blue: 1.0, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clipped envelope shading + fold lines + top flap.
    ctx.saveGState()
    ctx.addPath(envPath)
    ctx.clip()

    let envColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.89, green: 0.93, blue: 0.99, alpha: 1.0),
    ] as CFArray
    if let envGrad = CGGradient(colorsSpace: colorSpace, colors: envColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            envGrad,
            start: CGPoint(x: 512, y: envRect.maxY),
            end: CGPoint(x: 512, y: envRect.minY),
            options: []
        )
    }

    // Lower diagonal fold creases.
    let foldPath = CGMutablePath()
    foldPath.move(to: CGPoint(x: envRect.minX + 18, y: envRect.minY + 18))
    foldPath.addLine(to: CGPoint(x: 512, y: envRect.midY + 8))
    foldPath.addLine(to: CGPoint(x: envRect.maxX - 18, y: envRect.minY + 18))
    ctx.addPath(foldPath)
    ctx.setStrokeColor(CGColor(red: 0.16, green: 0.28, blue: 0.50, alpha: 0.14))
    ctx.setLineWidth(14)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    // Upper flap with soft shadow onto the envelope body.
    let flapPath = CGMutablePath()
    flapPath.move(to: CGPoint(x: envRect.minX - 10, y: envRect.maxY + 10))
    flapPath.addLine(to: CGPoint(x: envRect.maxX + 10, y: envRect.maxY + 10))
    flapPath.addLine(to: CGPoint(x: envRect.maxX + 10, y: envRect.maxY - 26))
    flapPath.addLine(to: CGPoint(x: 544, y: envRect.midY - 28))
    flapPath.addQuadCurve(to: CGPoint(x: 480, y: envRect.midY - 28), control: CGPoint(x: 512, y: envRect.midY - 50))
    flapPath.addLine(to: CGPoint(x: envRect.minX - 10, y: envRect.maxY - 26))
    flapPath.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 20, color: CGColor(red: 0.08, green: 0.16, blue: 0.34, alpha: 0.18))
    ctx.addPath(flapPath)
    ctx.setFillColor(CGColor(red: 0.99, green: 0.995, blue: 1.0, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp subtle flap highlight gradient.
    ctx.saveGState()
    ctx.addPath(flapPath)
    ctx.clip()
    let flapColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.94, green: 0.965, blue: 1.0, alpha: 1.0),
    ] as CFArray
    if let flapGrad = CGGradient(colorsSpace: colorSpace, colors: flapColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            flapGrad,
            start: CGPoint(x: 512, y: envRect.maxY),
            end: CGPoint(x: 512, y: envRect.midY - 40),
            options: []
        )
    }
    ctx.restoreGState()
    ctx.restoreGState() // end envelope clip

    // 4. Dual-agent relay seal centered on the envelope flap apex.
    let sealCenter = CGPoint(x: 512, y: envRect.midY - 24)
    let sealRadius: CGFloat = 76
    let sealRect = CGRect(
        x: sealCenter.x - sealRadius,
        y: sealCenter.y - sealRadius,
        width: sealRadius * 2,
        height: sealRadius * 2
    )
    let sealPath = CGPath(ellipseIn: sealRect, transform: nil)

    // Outer white ring + soft shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 16, color: CGColor(red: 0.06, green: 0.14, blue: 0.32, alpha: 0.35))
    ctx.addPath(sealPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    let innerRadius: CGFloat = 65
    let innerRect = CGRect(
        x: sealCenter.x - innerRadius,
        y: sealCenter.y - innerRadius,
        width: innerRadius * 2,
        height: innerRadius * 2
    )
    let innerPath = CGPath(ellipseIn: innerRect, transform: nil)

    ctx.saveGState()
    ctx.addPath(innerPath)
    ctx.clip()
    let sealColors = [
        CGColor(red: 0.26, green: 0.44, blue: 0.96, alpha: 1.0),
        CGColor(red: 0.06, green: 0.64, blue: 0.58, alpha: 1.0),
    ] as CFArray
    if let sealGrad = CGGradient(colorsSpace: colorSpace, colors: sealColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            sealGrad,
            start: CGPoint(x: innerRect.minX, y: innerRect.maxY),
            end: CGPoint(x: innerRect.maxX, y: innerRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // Bidirectional relay arrows inside the seal (⇄).
    let arrows = CGMutablePath()
    let cx = sealCenter.x
    let cy = sealCenter.y
    // Top arrow pointing right (→).
    arrows.move(to: CGPoint(x: cx - 32, y: cy + 14))
    arrows.addLine(to: CGPoint(x: cx + 30, y: cy + 14))
    arrows.move(to: CGPoint(x: cx + 14, y: cy + 30))
    arrows.addLine(to: CGPoint(x: cx + 32, y: cy + 14))
    arrows.addLine(to: CGPoint(x: cx + 14, y: cy - 2))
    // Bottom arrow pointing left (←).
    arrows.move(to: CGPoint(x: cx + 32, y: cy - 16))
    arrows.addLine(to: CGPoint(x: cx - 30, y: cy - 16))
    arrows.move(to: CGPoint(x: cx - 14, y: cy))
    arrows.addLine(to: CGPoint(x: cx - 32, y: cy - 16))
    arrows.addLine(to: CGPoint(x: cx - 14, y: cy - 32))

    ctx.addPath(arrows)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.98))
    ctx.setLineWidth(11)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    // Subtle crisp inner border around the tile.
    ctx.addPath(tilePath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(4)
    ctx.strokePath()

    ctx.restoreGState() // end tile clip

    guard let image = ctx.makeImage() else {
        fatalError("Unable to render icon image")
    }
    return image
}

private func writePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "GenerateIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url)
}

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate-icon.swift OUTPUT.iconset\n", stderr)
    exit(2)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, size) in specs {
    try writePNG(makeIconImage(pixelSize: size), to: outputDir.appendingPathComponent(filename))
}
