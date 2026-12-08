import AppKit
import CoreGraphics
import Foundation

func renderIcon(size: Int, scale: Int, to url: URL) throws {
    let px = size * scale
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let fpx = CGFloat(px)
    let rect = CGRect(x: 0, y: 0, width: fpx, height: fpx)
    let inset = fpx * 0.085
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let corner = cardRect.width * 0.225

    // Outer shadow
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -fpx * 0.02), blur: fpx * 0.05, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    let squircle = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    cg.addPath(squircle)
    cg.setFillColor(NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.18, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Gradient background clipped to squircle
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    let colors = [
        NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.18, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.11, green: 0.22, blue: 0.52, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.04, green: 0.56, blue: 0.78, alpha: 1.0).cgColor
    ] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.55, 1.0])!
    cg.drawLinearGradient(
        grad,
        start: CGPoint(x: cardRect.minX, y: cardRect.minY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.maxY),
        options: []
    )

    // Subtle radial glow
    let glowColors = [
        NSColor(calibratedRed: 0.25, green: 0.85, blue: 1.0, alpha: 0.32).cgColor,
        NSColor(calibratedRed: 0.25, green: 0.85, blue: 1.0, alpha: 0.0).cgColor
    ] as CFArray
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0.0, 1.0])!
    cg.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: cardRect.midX + fpx * 0.14, y: cardRect.midY + fpx * 0.16),
        startRadius: 0,
        endCenter: CGPoint(x: cardRect.midX + fpx * 0.14, y: cardRect.midY + fpx * 0.16),
        endRadius: fpx * 0.48,
        options: []
    )

    // Inner glass rim
    cg.addPath(squircle)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.24).cgColor)
    cg.setLineWidth(max(1.5, fpx * 0.014))
    cg.strokePath()
    cg.restoreGState()

    // Mac display body (center-left)
    let macW = fpx * 0.48
    let macH = fpx * 0.32
    let macRect = CGRect(x: fpx * 0.18, y: fpx * 0.40, width: macW, height: macH)
    let macPath = CGPath(roundedRect: macRect, cornerWidth: fpx * 0.045, cornerHeight: fpx * 0.045, transform: nil)

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -fpx * 0.015), blur: fpx * 0.03, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    cg.addPath(macPath)
    cg.setFillColor(NSColor.white.withAlphaComponent(0.95).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Mac screen inset
    let screenRect = macRect.insetBy(dx: fpx * 0.025, dy: fpx * 0.025)
    let screenPath = CGPath(roundedRect: screenRect, cornerWidth: fpx * 0.028, cornerHeight: fpx * 0.028, transform: nil)
    cg.saveGState()
    cg.addPath(screenPath)
    cg.clip()
    let scrColors = [
        NSColor(calibratedRed: 0.08, green: 0.13, blue: 0.25, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.12, green: 0.34, blue: 0.56, alpha: 1.0).cgColor
    ] as CFArray
    let scrGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: scrColors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(scrGrad, start: CGPoint(x: screenRect.minX, y: screenRect.minY), end: CGPoint(x: screenRect.maxX, y: screenRect.maxY), options: [])
    cg.restoreGState()

    // Mac stand
    let standW = fpx * 0.10
    let standH = fpx * 0.055
    let standRect = CGRect(x: macRect.midX - standW / 2, y: macRect.minY - standH, width: standW, height: standH)
    cg.setFillColor(NSColor.white.withAlphaComponent(0.85).cgColor)
    cg.fill(standRect)
    let baseRect = CGRect(x: macRect.midX - fpx * 0.11, y: standRect.minY - fpx * 0.022, width: fpx * 0.22, height: fpx * 0.022)
    cg.addPath(CGPath(roundedRect: baseRect, cornerWidth: fpx * 0.011, cornerHeight: fpx * 0.011, transform: nil))
    cg.fillPath()

    // Wireless pulse arcs between Mac and Phone
    cg.setStrokeColor(NSColor(calibratedRed: 0.45, green: 0.94, blue: 1.0, alpha: 0.95).cgColor)
    cg.setLineCap(.round)
    for (idx, r) in [0.065, 0.115].enumerated() {
        cg.setLineWidth(max(1.5, fpx * (idx == 0 ? 0.022 : 0.018)))
        cg.addArc(
            center: CGPoint(x: macRect.minX + fpx * 0.16, y: macRect.midY + fpx * 0.02),
            radius: fpx * r,
            startAngle: -.pi * 0.22,
            endAngle: .pi * 0.28,
            clockwise: false
        )
        cg.strokePath()
    }

    // Smartphone remote card (bottom-right overlapping Mac)
    let phoneW = fpx * 0.25
    let phoneH = fpx * 0.42
    let phoneRect = CGRect(x: fpx * 0.56, y: fpx * 0.22, width: phoneW, height: phoneH)
    let phonePath = CGPath(roundedRect: phoneRect, cornerWidth: fpx * 0.052, cornerHeight: fpx * 0.052, transform: nil)

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: -fpx * 0.01, height: -fpx * 0.018), blur: fpx * 0.04, color: NSColor.black.withAlphaComponent(0.42).cgColor)
    cg.addPath(phonePath)
    cg.setFillColor(NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    let phoneScreen = phoneRect.insetBy(dx: fpx * 0.022, dy: fpx * 0.024)
    let phoneScreenPath = CGPath(roundedRect: phoneScreen, cornerWidth: fpx * 0.036, cornerHeight: fpx * 0.036, transform: nil)
    cg.saveGState()
    cg.addPath(phoneScreenPath)
    cg.clip()
    let phColors = [
        NSColor(calibratedRed: 0.05, green: 0.45, blue: 0.85, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.18, green: 0.84, blue: 0.82, alpha: 1.0).cgColor
    ] as CFArray
    let phGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: phColors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(phGrad, start: CGPoint(x: phoneScreen.minX, y: phoneScreen.minY), end: CGPoint(x: phoneScreen.maxX, y: phoneScreen.maxY), options: [])

    // Cursor arrow inside phone touchpad
    let cx = phoneScreen.midX
    let cy = phoneScreen.midY + fpx * 0.02
    cg.move(to: CGPoint(x: cx - fpx * 0.035, y: cy + fpx * 0.055))
    cg.addLine(to: CGPoint(x: cx - fpx * 0.035, y: cy - fpx * 0.045))
    cg.addLine(to: CGPoint(x: cx - fpx * 0.005, y: cy - fpx * 0.020))
    cg.addLine(to: CGPoint(x: cx + fpx * 0.022, y: cy - fpx * 0.055))
    cg.addLine(to: CGPoint(x: cx + fpx * 0.042, y: cy - fpx * 0.042))
    cg.addLine(to: CGPoint(x: cx + fpx * 0.015, y: cy - fpx * 0.008))
    cg.addLine(to: CGPoint(x: cx + fpx * 0.048, y: cy - fpx * 0.002))
    cg.closePath()
    cg.setFillColor(NSColor.white.cgColor)
    cg.fillPath()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()

    let pngData = rep.representation(using: .png, properties: [:])!
    try pngData.write(to: url)
}

let iconsetURL = URL(fileURLWithPath: "Resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconsetURL)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let specs: [(Int, Int, String)] = [
    (16, 1, "icon_16x16.png"),
    (16, 2, "icon_16x16@2x.png"),
    (32, 1, "icon_32x32.png"),
    (32, 2, "icon_32x32@2x.png"),
    (128, 1, "icon_128x128.png"),
    (128, 2, "icon_128x128@2x.png"),
    (256, 1, "icon_256x256.png"),
    (256, 2, "icon_256x256@2x.png"),
    (512, 1, "icon_512x512.png"),
    (512, 2, "icon_512x512@2x.png")
]

for (sz, sc, name) in specs {
    try renderIcon(size: sz, scale: sc, to: iconsetURL.appendingPathComponent(name))
}
print("Generated iconset PNGs")
