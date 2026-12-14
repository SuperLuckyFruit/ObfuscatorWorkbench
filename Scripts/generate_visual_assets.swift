#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Palette & Geometry Helpers

struct Palette {
    static let obsidianDeep = CGColor(red: 0.043, green: 0.067, blue: 0.125, alpha: 1.0)     // #0B1120
    static let slateDark    = CGColor(red: 0.078, green: 0.118, blue: 0.212, alpha: 1.0)     // #141E36
    static let slateMid     = CGColor(red: 0.118, green: 0.161, blue: 0.231, alpha: 1.0)     // #1E293B
    static let slateCard    = CGColor(red: 0.145, green: 0.200, blue: 0.298, alpha: 0.92)    // #25334C
    static let slateSoft    = CGColor(red: 0.200, green: 0.267, blue: 0.380, alpha: 0.85)    // #334461

    static let sapphire     = CGColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0)     // #2563EB
    static let sapphireGlow = CGColor(red: 0.231, green: 0.510, blue: 0.965, alpha: 1.0)     // #3B82F6
    static let indigo       = CGColor(red: 0.388, green: 0.400, blue: 0.945, alpha: 1.0)     // #6366F1
    static let cyan         = CGColor(red: 0.024, green: 0.714, blue: 0.831, alpha: 1.0)     // #06B6D4
    static let cyanBright   = CGColor(red: 0.220, green: 0.741, blue: 0.973, alpha: 1.0)     // #38BDF8
    static let emerald      = CGColor(red: 0.063, green: 0.725, blue: 0.506, alpha: 1.0)     // #10B981
    static let emeraldBright = CGColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 1.0)    // #34D399
    static let amber        = CGColor(red: 0.961, green: 0.620, blue: 0.043, alpha: 1.0)     // #F59E0B
    static let violet       = CGColor(red: 0.545, green: 0.361, blue: 0.965, alpha: 1.0)     // #8B5CF6

    static let iceWhite     = CGColor(red: 0.945, green: 0.969, blue: 1.000, alpha: 1.0)     // #F1F7FF
    static let silverStroke = CGColor(red: 0.796, green: 0.835, blue: 0.882, alpha: 0.85)    // #CBD5E1
    static let steelStroke  = CGColor(red: 0.392, green: 0.455, blue: 0.545, alpha: 0.75)    // #64748B
}

func color(_ base: CGColor, alpha: CGFloat) -> CGColor {
    base.copy(alpha: alpha) ?? base
}

func makeRGBContext(width: Int, height: Int) -> CGContext {
    let cs = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: cs,
        bitmapInfo: bitmapInfo.rawValue
    ) else {
        fatalError("Failed to create CGContext \(width)x\(height)")
    }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx
}

func savePNG(_ ctx: CGContext, to url: URL) throws {
    guard let cgImage = ctx.makeImage() else {
        throw NSError(domain: "AssetGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to make CGImage for \(url.path)"])
    }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "AssetGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination for \(url.path)"])
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    if !CGImageDestinationFinalize(dest) {
        throw NSError(domain: "AssetGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize PNG for \(url.path)"])
    }
}

func drawLinearGradient(_ ctx: CGContext, in rect: CGRect, colors: [CGColor], locations: [CGFloat], start: CGPoint, end: CGPoint) {
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let grad = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locations) else { return }
    ctx.drawLinearGradient(grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func drawRadialGradient(_ ctx: CGContext, center: CGPoint, startRadius: CGFloat, endRadius: CGFloat, colors: [CGColor], locations: [CGFloat]) {
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let grad = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locations) else { return }
    ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: endRadius, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func squirclePath(rect: CGRect, cornerRadius: CGFloat? = nil) -> CGPath {
    let r = cornerRadius ?? min(rect.width, rect.height) * 0.2237
    return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

func shieldPath(center: CGPoint, width: CGFloat, height: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let topY = center.y + height * 0.50
    let shoulderY = center.y + height * 0.34
    let midY = center.y - height * 0.04
    let botY = center.y - height * 0.50
    let hw = width * 0.50

    p.move(to: CGPoint(x: center.x, y: topY))
    p.addCurve(
        to: CGPoint(x: center.x + hw, y: shoulderY),
        control1: CGPoint(x: center.x + hw * 0.42, y: topY - height * 0.02),
        control2: CGPoint(x: center.x + hw * 0.88, y: shoulderY + height * 0.09)
    )
    p.addCurve(
        to: CGPoint(x: center.x, y: botY),
        control1: CGPoint(x: center.x + hw, y: midY),
        control2: CGPoint(x: center.x + hw * 0.52, y: botY + height * 0.14)
    )
    p.addCurve(
        to: CGPoint(x: center.x - hw, y: shoulderY),
        control1: CGPoint(x: center.x - hw * 0.52, y: botY + height * 0.14),
        control2: CGPoint(x: center.x - hw, y: midY)
    )
    p.addCurve(
        to: CGPoint(x: center.x, y: topY),
        control1: CGPoint(x: center.x - hw * 0.88, y: shoulderY + height * 0.09),
        control2: CGPoint(x: center.x - hw * 0.42, y: topY - height * 0.02)
    )
    p.closeSubpath()
    return p
}

func hexagonPath(center: CGPoint, radius: CGFloat, rotation: CGFloat = .pi / 6) -> CGPath {
    let p = CGMutablePath()
    for i in 0..<6 {
        let angle = rotation + CGFloat(i) * (.pi / 3.0)
        let pt = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
    }
    p.closeSubpath()
    return p
}

func drawRoundedBox(_ ctx: CGContext, rect: CGRect, radius: CGFloat, fill: CGColor, stroke: CGColor?, lineWidth: CGFloat = 1.5) {
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setFillColor(fill)
    ctx.fillPath()
    if let stroke = stroke {
        ctx.addPath(path)
        ctx.setStrokeColor(stroke)
        ctx.setLineWidth(lineWidth)
        ctx.strokePath()
    }
    ctx.restoreGState()
}

func drawNode(_ ctx: CGContext, center: CGPoint, radius: CGFloat, fill: CGColor, stroke: CGColor? = nil, lineWidth: CGFloat = 2.0, glow: CGColor? = nil) {
    ctx.saveGState()
    if let glow = glow {
        drawRadialGradient(ctx, center: center, startRadius: 0, endRadius: radius * 2.6, colors: [color(glow, alpha: 0.45), color(glow, alpha: 0.0)], locations: [0, 1])
    }
    let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    ctx.setFillColor(fill)
    ctx.fillEllipse(in: rect)
    if let stroke = stroke {
        ctx.setStrokeColor(stroke)
        ctx.setLineWidth(lineWidth)
        ctx.strokeEllipse(in: rect)
    }
    ctx.restoreGState()
}

func drawCheckmark(_ ctx: CGContext, center: CGPoint, size: CGFloat, color strokeColor: CGColor, lineWidth: CGFloat) {
    ctx.saveGState()
    ctx.setStrokeColor(strokeColor)
    ctx.setLineWidth(lineWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: center.x - size * 0.42, y: center.y - size * 0.04))
    ctx.addLine(to: CGPoint(x: center.x - size * 0.10, y: center.y - size * 0.34))
    ctx.addLine(to: CGPoint(x: center.x + size * 0.44, y: center.y + size * 0.34))
    ctx.strokePath()
    ctx.restoreGState()
}

func drawCodeBracePair(_ ctx: CGContext, center: CGPoint, width: CGFloat, height: CGFloat, strokeColor: CGColor, lineWidth: CGFloat) {
    ctx.saveGState()
    ctx.setStrokeColor(strokeColor)
    ctx.setLineWidth(lineWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Left brace < or {
    let lx = center.x - width * 0.34
    ctx.move(to: CGPoint(x: lx + width * 0.12, y: center.y + height * 0.42))
    ctx.addCurve(
        to: CGPoint(x: lx - width * 0.12, y: center.y),
        control1: CGPoint(x: lx - width * 0.04, y: center.y + height * 0.40),
        control2: CGPoint(x: lx + width * 0.02, y: center.y + height * 0.08)
    )
    ctx.addCurve(
        to: CGPoint(x: lx + width * 0.12, y: center.y - height * 0.42),
        control1: CGPoint(x: lx + width * 0.02, y: center.y - height * 0.08),
        control2: CGPoint(x: lx - width * 0.04, y: center.y - height * 0.40)
    )
    ctx.strokePath()

    // Right brace }
    let rx = center.x + width * 0.34
    ctx.move(to: CGPoint(x: rx - width * 0.12, y: center.y + height * 0.42))
    ctx.addCurve(
        to: CGPoint(x: rx + width * 0.12, y: center.y),
        control1: CGPoint(x: rx + width * 0.04, y: center.y + height * 0.40),
        control2: CGPoint(x: rx - width * 0.02, y: center.y + height * 0.08)
    )
    ctx.addCurve(
        to: CGPoint(x: rx - width * 0.12, y: center.y - height * 0.42),
        control1: CGPoint(x: rx - width * 0.02, y: center.y - height * 0.08),
        control2: CGPoint(x: rx + width * 0.04, y: center.y - height * 0.40)
    )
    ctx.strokePath()
    ctx.restoreGState()
}

// MARK: - Sidebar mark and macOS app icon

/// The sidebar uses this drawing as a tintable template. The application icon
/// adds a light macOS tile, so the mark stays visible against any desktop.
func drawWorkbenchCube(in ctx: CGContext, center: CGPoint, size: CGFloat) {
    let scale = size / 26
    let teal = CGColor(srgbRed: 20 / 255, green: 106 / 255, blue: 125 / 255, alpha: 1)
    let x: CGFloat = 10.35
    let y: CGFloat = 5.94
    let corners = [
        CGPoint(x: 0, y: 2*y), CGPoint(x: x, y: y), CGPoint(x: x, y: -y),
        CGPoint(x: 0, y: -2*y), CGPoint(x: -x, y: -y), CGPoint(x: -x, y: y)
    ]
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.scaleBy(x: scale, y: scale)
    ctx.setStrokeColor(teal)
    ctx.setLineWidth(size < 24 ? 2.25 : 2.05)
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)

    // Round the six joins slightly while keeping the faces planar.
    ctx.move(to: CGPoint(x: 0.5*x, y: 1.5*y))
    for i in 1...6 {
        ctx.addArc(tangent1End: corners[i % 6], tangent2End: corners[(i + 1) % 6], radius: 1.55)
    }
    ctx.closePath()
    for index in [1, 3, 5] {
        ctx.move(to: .zero)
        ctx.addLine(to: corners[index])
    }
    ctx.strokePath()

    // Three short dashed edges meet behind the front corner. At Finder's
    // smallest size, keep the silhouette open instead of merging the dashes.
    if size >= 14 {
        ctx.setLineWidth(1.88)
        for index in [0, 2, 4] {
            let tip = corners[index]
            for start: CGFloat in [0.08, 0.45, 0.82] {
                ctx.move(to: CGPoint(x: tip.x * start, y: tip.y * start))
                ctx.addLine(to: CGPoint(x: tip.x * (start + 0.1), y: tip.y * (start + 0.1)))
            }
        }
        ctx.strokePath()
    }
    ctx.restoreGState()
}

func drawAppIcon(in ctx: CGContext, size: CGFloat) {
    let inset = (size * 100 / 1024).rounded()
    let edge = size - 2 * inset
    let tile = CGRect(x: inset, y: inset, width: edge, height: edge)
    let outline = squirclePath(rect: tile)
    let paper = CGColor(srgbRed: 0.986, green: 0.995, blue: 1, alpha: 1)
    let base = CGColor(srgbRed: 0.91, green: 0.945, blue: 0.956, alpha: 1)
    let shade = CGColor(srgbRed: 0.04, green: 0.16, blue: 0.20, alpha: 0.20)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.012), blur: size * 0.025, color: shade)
    ctx.addPath(outline)
    ctx.setFillColor(paper)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(outline)
    ctx.clip()
    drawLinearGradient(ctx, in: tile, colors: [paper, base], locations: [0, 1],
                       start: CGPoint(x: tile.midX, y: tile.maxY), end: CGPoint(x: tile.midX, y: tile.minY))
    ctx.addPath(outline)
    ctx.setLineWidth(max(0.8, size * 0.004))
    ctx.setStrokeColor(color(shade, alpha: 0.14))
    ctx.strokePath()
    ctx.restoreGState()

    let logoSize = size <= 32 ? size * 0.63 : size * 0.566
    drawWorkbenchCube(in: ctx, center: CGPoint(x: tile.midX, y: tile.midY), size: logoSize)
}

// MARK: - Hero Illustrations

func renderHeroOnboarding(to url: URL) throws {
    let w = 960, h = 420
    let ctx = makeRGBContext(width: w, height: h)

    // Subtle soft ambient glows (transparent edges, safe for light & dark modes)
    drawRadialGradient(ctx, center: CGPoint(x: 480, y: 215), startRadius: 10, endRadius: 230, colors: [color(Palette.sapphireGlow, alpha: 0.20), color(Palette.sapphire, alpha: 0.0)], locations: [0, 1])
    drawRadialGradient(ctx, center: CGPoint(x: 200, y: 220), startRadius: 10, endRadius: 150, colors: [color(Palette.indigo, alpha: 0.14), color(Palette.indigo, alpha: 0.0)], locations: [0, 1])
    drawRadialGradient(ctx, center: CGPoint(x: 760, y: 210), startRadius: 10, endRadius: 150, colors: [color(Palette.cyan, alpha: 0.16), color(Palette.cyan, alpha: 0.0)], locations: [0, 1])

    // Connecting spline paths Left -> Center -> Right
    ctx.saveGState()
    ctx.setStrokeColor(color(Palette.sapphireGlow, alpha: 0.55))
    ctx.setLineWidth(2.5)
    ctx.setLineDash(phase: 0, lengths: [7, 5])
    ctx.move(to: CGPoint(x: 270, y: 252))
    ctx.addCurve(to: CGPoint(x: 396, y: 222), control1: CGPoint(x: 320, y: 265), control2: CGPoint(x: 350, y: 222))
    ctx.move(to: CGPoint(x: 270, y: 170))
    ctx.addCurve(to: CGPoint(x: 396, y: 196), control1: CGPoint(x: 325, y: 155), control2: CGPoint(x: 350, y: 196))
    ctx.strokePath()

    ctx.setStrokeColor(color(Palette.cyan, alpha: 0.65))
    ctx.move(to: CGPoint(x: 564, y: 222))
    ctx.addCurve(to: CGPoint(x: 690, y: 252), control1: CGPoint(x: 615, y: 222), control2: CGPoint(x: 642, y: 265))
    ctx.move(to: CGPoint(x: 564, y: 196))
    ctx.addCurve(to: CGPoint(x: 690, y: 170), control1: CGPoint(x: 615, y: 196), control2: CGPoint(x: 642, y: 155))
    ctx.strokePath()
    ctx.restoreGState()

    // LEFT CLUSTER: Source AST Card & Syntax Tree
    let leftCard = CGRect(x: 64, y: 102, width: 214, height: 216)
    drawRoundedBox(ctx, rect: leftCard, radius: 18, fill: Palette.slateDark, stroke: color(Palette.sapphireGlow, alpha: 0.65), lineWidth: 2.0)

    // Card header bar dots
    drawNode(ctx, center: CGPoint(x: 86, y: 298), radius: 4.5, fill: color(Palette.cyanBright, alpha: 0.85))
    drawNode(ctx, center: CGPoint(x: 101, y: 298), radius: 4.5, fill: color(Palette.sapphireGlow, alpha: 0.85))
    drawNode(ctx, center: CGPoint(x: 116, y: 298), radius: 4.5, fill: color(Palette.indigo, alpha: 0.85))

    // AST tree inside left card
    let rootPt = CGPoint(x: 171, y: 266)
    let childL = CGPoint(x: 118, y: 216)
    let childR = CGPoint(x: 224, y: 216)
    let leaf1 = CGPoint(x: 94, y: 164)
    let leaf2 = CGPoint(x: 144, y: 164)
    let leaf3 = CGPoint(x: 204, y: 164)
    let leaf4 = CGPoint(x: 246, y: 164)

    ctx.saveGState()
    ctx.setStrokeColor(color(Palette.sapphireGlow, alpha: 0.70))
    ctx.setLineWidth(2.2)
    for (a, b) in [(rootPt, childL), (rootPt, childR), (childL, leaf1), (childL, leaf2), (childR, leaf3), (childR, leaf4)] {
        ctx.move(to: a); ctx.addLine(to: b)
    }
    ctx.strokePath()
    ctx.restoreGState()

    drawNode(ctx, center: rootPt, radius: 11, fill: Palette.sapphire, stroke: Palette.iceWhite, lineWidth: 2)
    drawNode(ctx, center: childL, radius: 8.5, fill: Palette.indigo, stroke: Palette.cyanBright, lineWidth: 1.8)
    drawNode(ctx, center: childR, radius: 8.5, fill: Palette.indigo, stroke: Palette.cyanBright, lineWidth: 1.8)
    for lf in [leaf1, leaf2, leaf3, leaf4] {
        drawNode(ctx, center: lf, radius: 6, fill: Palette.slateCard, stroke: Palette.cyanBright, lineWidth: 1.6)
    }
    // Abstract code bars at bottom of left card
    drawRoundedBox(ctx, rect: CGRect(x: 86, y: 132, width: 96, height: 8), radius: 4, fill: color(Palette.iceWhite, alpha: 0.55), stroke: nil)
    drawRoundedBox(ctx, rect: CGRect(x: 86, y: 118, width: 156, height: 8), radius: 4, fill: color(Palette.cyanBright, alpha: 0.45), stroke: nil)

    // CENTER: Concentric Orbital Rings + Cryptographic Shield
    let center = CGPoint(x: 480, y: 210)
    ctx.saveGState()
    ctx.setStrokeColor(color(Palette.cyanBright, alpha: 0.32))
    ctx.setLineWidth(2.0)
    ctx.strokeEllipse(in: CGRect(x: center.x - 134, y: center.y - 134, width: 268, height: 268))
    ctx.setStrokeColor(color(Palette.sapphireGlow, alpha: 0.45))
    ctx.setLineDash(phase: 0, lengths: [10, 6])
    ctx.strokeEllipse(in: CGRect(x: center.x - 110, y: center.y - 110, width: 220, height: 220))
    ctx.restoreGState()

    // Orbital nodes
    drawNode(ctx, center: CGPoint(x: center.x - 110, y: center.y + 42), radius: 7, fill: Palette.sapphireGlow, stroke: Palette.iceWhite, lineWidth: 1.5, glow: Palette.sapphireGlow)
    drawNode(ctx, center: CGPoint(x: center.x + 110, y: center.y - 42), radius: 7, fill: Palette.cyan, stroke: Palette.iceWhite, lineWidth: 1.5, glow: Palette.cyan)
    drawNode(ctx, center: CGPoint(x: center.x + 48, y: center.y + 124), radius: 6, fill: Palette.emerald, stroke: Palette.iceWhite, lineWidth: 1.5, glow: Palette.emerald)

    let centerShield = shieldPath(center: CGPoint(x: center.x, y: center.y - 4), width: 152, height: 176)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: CGColor(red: 0.05, green: 0.15, blue: 0.42, alpha: 0.55))
    ctx.addPath(centerShield)
    ctx.setFillColor(Palette.obsidianDeep)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(centerShield)
    ctx.clip()
    drawLinearGradient(
        ctx,
        in: centerShield.boundingBox,
        colors: [CGColor(red: 0.145, green: 0.235, blue: 0.420, alpha: 1.0), CGColor(red: 0.059, green: 0.094, blue: 0.184, alpha: 1.0)],
        locations: [0, 1],
        start: CGPoint(x: center.x - 40, y: center.y + 90),
        end: CGPoint(x: center.x + 45, y: center.y - 90)
    )
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(centerShield)
    ctx.setStrokeColor(Palette.cyanBright)
    ctx.setLineWidth(3.5)
    ctx.strokePath()
    ctx.restoreGState()

    drawCodeBracePair(ctx, center: CGPoint(x: center.x, y: center.y + 4), width: 84, height: 74, strokeColor: Palette.iceWhite, lineWidth: 6.0)
    let midHex = hexagonPath(center: CGPoint(x: center.x, y: center.y + 4), radius: 22, rotation: .pi / 2)
    ctx.saveGState()
    ctx.addPath(midHex); ctx.setFillColor(Palette.sapphire); ctx.fillPath()
    ctx.addPath(midHex); ctx.setStrokeColor(Palette.iceWhite); ctx.setLineWidth(2.5); ctx.strokePath()
    ctx.restoreGState()
    drawCheckmark(ctx, center: CGPoint(x: center.x, y: center.y + 4), size: 22, color: Palette.emeraldBright, lineWidth: 3.5)

    // RIGHT CLUSTER: Mach-O Binary Layers & Seal
    let rightCard = CGRect(x: 682, y: 102, width: 214, height: 216)
    drawRoundedBox(ctx, rect: rightCard, radius: 18, fill: Palette.slateDark, stroke: color(Palette.cyan, alpha: 0.70), lineWidth: 2.0)

    // Stacked Mach-O segment slices
    let segColors = [Palette.sapphireGlow, Palette.cyan, Palette.indigo, Palette.emerald]
    for idx in 0..<4 {
        let y = 266 - CGFloat(idx) * 34
        let segRect = CGRect(x: 706, y: y, width: 166, height: 24)
        drawRoundedBox(ctx, rect: segRect, radius: 7, fill: color(segColors[idx], alpha: 0.22), stroke: color(segColors[idx], alpha: 0.85), lineWidth: 1.6)
        // Hex block ticks
        drawRoundedBox(ctx, rect: CGRect(x: 716, y: y + 8, width: 32, height: 8), radius: 3, fill: color(segColors[idx], alpha: 0.90), stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: 756, y: y + 8, width: 54, height: 8), radius: 3, fill: color(Palette.iceWhite, alpha: 0.55), stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: 818, y: y + 8, width: 42, height: 8), radius: 3, fill: color(Palette.iceWhite, alpha: 0.30), stroke: nil)
    }

    // Verified emerald seal badge at bottom-right of right card
    let sealCenter = CGPoint(x: 850, y: 132)
    drawNode(ctx, center: sealCenter, radius: 22, fill: Palette.emerald, stroke: Palette.iceWhite, lineWidth: 2.5, glow: Palette.emerald)
    drawCheckmark(ctx, center: sealCenter, size: 22, color: Palette.iceWhite, lineWidth: 3.5)

    try savePNG(ctx, to: url)
}

func renderHeroPipelineOverview(to url: URL) throws {
    let w = 960, h = 260
    let ctx = makeRGBContext(width: w, height: h)

    // Ambient horizontal flow glow
    drawRadialGradient(ctx, center: CGPoint(x: 200, y: 130), startRadius: 5, endRadius: 140, colors: [color(Palette.sapphireGlow, alpha: 0.20), color(Palette.sapphire, alpha: 0.0)], locations: [0, 1])
    drawRadialGradient(ctx, center: CGPoint(x: 480, y: 130), startRadius: 5, endRadius: 150, colors: [color(Palette.cyan, alpha: 0.20), color(Palette.cyan, alpha: 0.0)], locations: [0, 1])
    drawRadialGradient(ctx, center: CGPoint(x: 760, y: 130), startRadius: 5, endRadius: 140, colors: [color(Palette.emerald, alpha: 0.20), color(Palette.emerald, alpha: 0.0)], locations: [0, 1])

    // Connecting pipeline bus tracks
    ctx.saveGState()
    ctx.setStrokeColor(color(Palette.sapphireGlow, alpha: 0.65))
    ctx.setLineWidth(3.0)
    ctx.move(to: CGPoint(x: 270, y: 130))
    ctx.addLine(to: CGPoint(x: 404, y: 130))
    ctx.strokePath()

    ctx.setStrokeColor(color(Palette.cyan, alpha: 0.65))
    ctx.move(to: CGPoint(x: 556, y: 130))
    ctx.addLine(to: CGPoint(x: 690, y: 130))
    ctx.strokePath()

    // Upper & lower telemetry trace arcs
    ctx.setStrokeColor(color(Palette.steelStroke, alpha: 0.45))
    ctx.setLineWidth(1.6)
    ctx.setLineDash(phase: 0, lengths: [6, 5])
    ctx.move(to: CGPoint(x: 256, y: 162))
    ctx.addCurve(to: CGPoint(x: 416, y: 162), control1: CGPoint(x: 310, y: 198), control2: CGPoint(x: 362, y: 198))
    ctx.move(to: CGPoint(x: 544, y: 98))
    ctx.addCurve(to: CGPoint(x: 704, y: 98), control1: CGPoint(x: 598, y: 62), control2: CGPoint(x: 650, y: 62))
    ctx.strokePath()
    ctx.restoreGState()

    // Pulse nodes along tracks
    drawNode(ctx, center: CGPoint(x: 337, y: 130), radius: 6, fill: Palette.cyanBright, stroke: Palette.obsidianDeep, lineWidth: 1.5, glow: Palette.cyanBright)
    drawNode(ctx, center: CGPoint(x: 623, y: 130), radius: 6, fill: Palette.emeraldBright, stroke: Palette.obsidianDeep, lineWidth: 1.5, glow: Palette.emerald)

    // Stage Card 1: Source AST
    drawRoundedBox(ctx, rect: CGRect(x: 92, y: 54, width: 178, height: 152), radius: 22, fill: Palette.slateDark, stroke: Palette.sapphireGlow, lineWidth: 2.2)
    drawCodeBracePair(ctx, center: CGPoint(x: 181, y: 142), width: 70, height: 56, strokeColor: Palette.iceWhite, lineWidth: 4.5)
    drawNode(ctx, center: CGPoint(x: 181, y: 142), radius: 9, fill: Palette.sapphireGlow, stroke: Palette.iceWhite, lineWidth: 2)
    drawRoundedBox(ctx, rect: CGRect(x: 126, y: 80, width: 110, height: 10), radius: 5, fill: color(Palette.sapphireGlow, alpha: 0.45), stroke: nil)

    // Stage Card 2: Binary / Build Core
    let hexCenter = CGPoint(x: 480, y: 130)
    let hexOuter = hexagonPath(center: hexCenter, radius: 78, rotation: 0)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: CGColor(red: 0, green: 0.1, blue: 0.25, alpha: 0.45))
    ctx.addPath(hexOuter); ctx.setFillColor(Palette.slateDark); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(hexOuter); ctx.setStrokeColor(Palette.cyan); ctx.setLineWidth(2.6); ctx.strokePath()
    ctx.restoreGState()
    // Inner Mach-O slices
    for i in -1...1 {
        let sy = hexCenter.y + CGFloat(i) * 24 - 8
        drawRoundedBox(ctx, rect: CGRect(x: hexCenter.x - 36, y: sy, width: 72, height: 16), radius: 5, fill: color(Palette.cyan, alpha: 0.25), stroke: Palette.cyanBright, lineWidth: 1.5)
    }

    // Stage Card 3: Verification Seal
    drawRoundedBox(ctx, rect: CGRect(x: 690, y: 54, width: 178, height: 152), radius: 22, fill: Palette.slateDark, stroke: Palette.emerald, lineWidth: 2.2)
    let sPath = shieldPath(center: CGPoint(x: 779, y: 130), width: 76, height: 88)
    ctx.saveGState()
    ctx.addPath(sPath); ctx.setFillColor(color(Palette.emerald, alpha: 0.20)); ctx.fillPath()
    ctx.addPath(sPath); ctx.setStrokeColor(Palette.emeraldBright); ctx.setLineWidth(2.4); ctx.strokePath()
    ctx.restoreGState()
    drawCheckmark(ctx, center: CGPoint(x: 779, y: 130), size: 32, color: Palette.emeraldBright, lineWidth: 4.5)

    try savePNG(ctx, to: url)
}

// MARK: - Empty States (480x360, transparent BG)

enum EmptyStateKind {
    case projectWorkspace
    case symbolScan
    case auditReport
    case snapshotsWhitelist
}

func renderEmptyState(_ kind: EmptyStateKind, to url: URL) throws {
    let w = 480, h = 360
    let ctx = makeRGBContext(width: w, height: h)
    let cx = CGFloat(w) / 2, cy = CGFloat(h) / 2

    // Soft centered glow
    let accent: CGColor = {
        switch kind {
        case .projectWorkspace: return Palette.sapphireGlow
        case .symbolScan: return Palette.cyan
        case .auditReport: return Palette.emerald
        case .snapshotsWhitelist: return Palette.indigo
        }
    }()
    drawRadialGradient(ctx, center: CGPoint(x: cx, y: cy), startRadius: 10, endRadius: 165, colors: [color(accent, alpha: 0.18), color(accent, alpha: 0.0)], locations: [0, 1])

    // Dashed outer blueprint frame
    ctx.saveGState()
    let ring = CGPath(roundedRect: CGRect(x: 92, y: 52, width: 296, height: 256), cornerWidth: 28, cornerHeight: 28, transform: nil)
    ctx.addPath(ring)
    ctx.setStrokeColor(color(Palette.steelStroke, alpha: 0.40))
    ctx.setLineWidth(2.0)
    ctx.setLineDash(phase: 0, lengths: [8, 6])
    ctx.strokePath()
    ctx.restoreGState()

    switch kind {
    case .projectWorkspace:
        // Blueprint card + Xcode document + IPA cube + shield badge
        drawRoundedBox(ctx, rect: CGRect(x: 126, y: 84, width: 170, height: 192), radius: 18, fill: Palette.slateDark, stroke: Palette.sapphireGlow, lineWidth: 2.2)
        drawRoundedBox(ctx, rect: CGRect(x: 148, y: 234, width: 92, height: 12), radius: 5, fill: color(Palette.iceWhite, alpha: 0.65), stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: 148, y: 208, width: 126, height: 10), radius: 5, fill: color(Palette.sapphireGlow, alpha: 0.55), stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: 148, y: 184, width: 104, height: 10), radius: 5, fill: color(Palette.cyanBright, alpha: 0.45), stroke: nil)
        drawCodeBracePair(ctx, center: CGPoint(x: 211, y: 132), width: 64, height: 46, strokeColor: Palette.cyanBright, lineWidth: 4.0)

        // Overlapping .ipa / security badge on right
        let badge = shieldPath(center: CGPoint(x: 312, y: 154), width: 96, height: 112)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 12, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.4))
        ctx.addPath(badge); ctx.setFillColor(Palette.obsidianDeep); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(badge); ctx.setStrokeColor(Palette.cyanBright); ctx.setLineWidth(2.6); ctx.strokePath()
        ctx.restoreGState()
        // Plus / Drop arrow inside shield
        ctx.saveGState()
        ctx.setStrokeColor(Palette.emeraldBright)
        ctx.setLineWidth(4.0)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 312, y: 174)); ctx.addLine(to: CGPoint(x: 312, y: 134))
        ctx.move(to: CGPoint(x: 294, y: 150)); ctx.addLine(to: CGPoint(x: 312, y: 132)); ctx.addLine(to: CGPoint(x: 330, y: 150))
        ctx.strokePath()
        ctx.restoreGState()

    case .symbolScan:
        // Floating AST nodes + magnifying prism radar
        drawRoundedBox(ctx, rect: CGRect(x: 118, y: 92, width: 220, height: 176), radius: 18, fill: Palette.slateDark, stroke: color(Palette.cyan, alpha: 0.65), lineWidth: 2.0)
        let n1 = CGPoint(x: 174, y: 220)
        let n2 = CGPoint(x: 224, y: 184)
        let n3 = CGPoint(x: 168, y: 140)
        let n4 = CGPoint(x: 278, y: 212)
        ctx.saveGState()
        ctx.setStrokeColor(color(Palette.sapphireGlow, alpha: 0.70))
        ctx.setLineWidth(2.4)
        ctx.move(to: n1); ctx.addLine(to: n2); ctx.addLine(to: n4)
        ctx.move(to: n2); ctx.addLine(to: n3)
        ctx.strokePath()
        ctx.restoreGState()
        drawNode(ctx, center: n1, radius: 10, fill: Palette.sapphire, stroke: Palette.iceWhite, lineWidth: 2)
        drawNode(ctx, center: n2, radius: 12, fill: Palette.cyan, stroke: Palette.iceWhite, lineWidth: 2)
        drawNode(ctx, center: n3, radius: 9, fill: Palette.indigo, stroke: Palette.iceWhite, lineWidth: 1.8)
        drawNode(ctx, center: n4, radius: 9, fill: Palette.emerald, stroke: Palette.iceWhite, lineWidth: 1.8)

        // Magnifying lens overlapping right side
        let lensCenter = CGPoint(x: 286, y: 148)
        ctx.saveGState()
        ctx.setStrokeColor(Palette.cyanBright)
        ctx.setLineWidth(6.0)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: lensCenter.x + 32, y: lensCenter.y - 32))
        ctx.addLine(to: CGPoint(x: lensCenter.x + 58, y: lensCenter.y - 58))
        ctx.strokePath()
        ctx.restoreGState()

        ctx.saveGState()
        let lensRect = CGRect(x: lensCenter.x - 44, y: lensCenter.y - 44, width: 88, height: 88)
        ctx.setFillColor(color(Palette.obsidianDeep, alpha: 0.85))
        ctx.fillEllipse(in: lensRect)
        ctx.setStrokeColor(Palette.cyanBright)
        ctx.setLineWidth(3.5)
        ctx.strokeEllipse(in: lensRect)
        ctx.restoreGState()
        drawCodeBracePair(ctx, center: lensCenter, width: 42, height: 34, strokeColor: Palette.iceWhite, lineWidth: 3.5)

    case .auditReport:
        // Dual comparison cards + central 4-gate shield
        drawRoundedBox(ctx, rect: CGRect(x: 112, y: 100, width: 124, height: 162), radius: 16, fill: Palette.slateDark, stroke: color(Palette.sapphireGlow, alpha: 0.75), lineWidth: 2.0)
        drawRoundedBox(ctx, rect: CGRect(x: 244, y: 100, width: 124, height: 162), radius: 16, fill: Palette.slateDark, stroke: color(Palette.emerald, alpha: 0.85), lineWidth: 2.0)

        for i in 0..<4 {
            let y = 224 - CGFloat(i) * 28
            drawRoundedBox(ctx, rect: CGRect(x: 130, y: y, width: 86, height: 10), radius: 4, fill: color(Palette.sapphireGlow, alpha: 0.55), stroke: nil)
            drawRoundedBox(ctx, rect: CGRect(x: 262, y: y, width: 86, height: 10), radius: 4, fill: color(Palette.emeraldBright, alpha: 0.55), stroke: nil)
        }

        // Center 4-Gate Shield
        let sh = shieldPath(center: CGPoint(x: cx, y: cy - 4), width: 98, height: 114)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.5))
        ctx.addPath(sh); ctx.setFillColor(Palette.obsidianDeep); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(sh); ctx.setStrokeColor(Palette.emeraldBright); ctx.setLineWidth(2.8); ctx.strokePath()
        ctx.restoreGState()
        // 2x2 gate mini-tiles inside shield
        let gSize: CGFloat = 15
        let gx0 = cx - 17, gy0 = cy - 2
        drawRoundedBox(ctx, rect: CGRect(x: gx0, y: gy0 + 4, width: gSize, height: gSize), radius: 4, fill: Palette.sapphireGlow, stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: gx0 + 19, y: gy0 + 4, width: gSize, height: gSize), radius: 4, fill: Palette.cyan, stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: gx0, y: gy0 - 15, width: gSize, height: gSize), radius: 4, fill: Palette.indigo, stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: gx0 + 19, y: gy0 - 15, width: gSize, height: gSize), radius: 4, fill: Palette.emerald, stroke: nil)

    case .snapshotsWhitelist:
        // Stacked snapshot layers + hexagonal SHA-256 vault lock
        drawRoundedBox(ctx, rect: CGRect(x: 132, y: 126, width: 216, height: 138), radius: 16, fill: color(Palette.slateMid, alpha: 0.80), stroke: color(Palette.indigo, alpha: 0.55), lineWidth: 1.8)
        drawRoundedBox(ctx, rect: CGRect(x: 120, y: 106, width: 216, height: 138), radius: 16, fill: Palette.slateDark, stroke: color(Palette.cyanBright, alpha: 0.75), lineWidth: 2.2)

        // Vault hex lock in center
        let lockCenter = CGPoint(x: 228, y: 175)
        let hx = hexagonPath(center: lockCenter, radius: 44, rotation: .pi / 6)
        ctx.saveGState()
        ctx.addPath(hx); ctx.setFillColor(Palette.obsidianDeep); ctx.fillPath()
        ctx.addPath(hx); ctx.setStrokeColor(Palette.indigo); ctx.setLineWidth(2.8); ctx.strokePath()
        ctx.restoreGState()

        // Padlock shackle + body inside hex
        ctx.saveGState()
        ctx.setStrokeColor(Palette.iceWhite)
        ctx.setLineWidth(3.5)
        ctx.addArc(center: CGPoint(x: lockCenter.x, y: lockCenter.y + 8), radius: 12, startAngle: 0, endAngle: .pi, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
        drawRoundedBox(ctx, rect: CGRect(x: lockCenter.x - 17, y: lockCenter.y - 18, width: 34, height: 26), radius: 6, fill: Palette.sapphireGlow, stroke: Palette.iceWhite, lineWidth: 1.8)

        // Rollback circular arrow on right
        ctx.saveGState()
        ctx.setStrokeColor(Palette.emeraldBright)
        ctx.setLineWidth(3.5)
        ctx.setLineCap(.round)
        ctx.addArc(center: CGPoint(x: 332, y: 124), radius: 22, startAngle: .pi * 0.25, endAngle: .pi * 1.65, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
        drawNode(ctx, center: CGPoint(x: 348, y: 140), radius: 5, fill: Palette.emeraldBright)
    }

    try savePNG(ctx, to: url)
}

// MARK: - 14 Pipeline Stage Icons (256x256, transparent BG)

enum StageAssetKind: String, CaseIterable {
    case sourceScan = "stage_source_scan"
    case sourcePlan = "stage_source_plan"
    case sourceTransform = "stage_source_transform"
    case sourceStructure = "stage_source_structure"
    case sourceVerify = "stage_source_verify"

    case ipaUnpack = "stage_ipa_unpack"
    case ipaMapping = "stage_ipa_mapping"
    case ipaMacho = "stage_ipa_macho"
    case ipaResources = "stage_ipa_resources"
    case ipaCodesign = "stage_ipa_codesign"

    case buildPrepare = "stage_build_prepare"
    case buildArchive = "stage_build_archive"
    case buildExport = "stage_build_export"
    case buildVerify = "stage_build_verify"

    var accentColor: CGColor {
        switch self {
        case .sourceScan, .buildPrepare: return Palette.sapphireGlow
        case .sourcePlan, .ipaMapping: return Palette.indigo
        case .sourceTransform, .ipaUnpack, .buildArchive: return Palette.cyan
        case .sourceStructure, .ipaMacho: return Palette.violet
        case .ipaResources, .buildExport: return Palette.cyanBright
        case .sourceVerify, .ipaCodesign, .buildVerify: return Palette.emerald
        }
    }
}

func renderStageIcon(_ kind: StageAssetKind, to url: URL) throws {
    let s = 256
    let ctx = makeRGBContext(width: s, height: s)
    let cx: CGFloat = 128, cy: CGFloat = 128
    let accent = kind.accentColor

    // Cohesive dark-slate rounded squircle container with subtle glow & colored rim
    let badgeRect = CGRect(x: 22, y: 22, width: 212, height: 212)
    let badgePath = squirclePath(rect: badgeRect, cornerRadius: 50)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 12, color: CGColor(red: 0, green: 0.04, blue: 0.14, alpha: 0.32))
    ctx.addPath(badgePath)
    ctx.setFillColor(Palette.obsidianDeep)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.clip()
    drawLinearGradient(
        ctx,
        in: badgeRect,
        colors: [CGColor(red: 0.114, green: 0.165, blue: 0.282, alpha: 1.0), CGColor(red: 0.047, green: 0.071, blue: 0.141, alpha: 1.0)],
        locations: [0, 1],
        start: CGPoint(x: badgeRect.minX, y: badgeRect.maxY),
        end: CGPoint(x: badgeRect.maxX, y: badgeRect.minY)
    )
    drawRadialGradient(ctx, center: CGPoint(x: cx, y: cy + 38), startRadius: 5, endRadius: 125, colors: [color(accent, alpha: 0.28), color(accent, alpha: 0.0)], locations: [0, 1])
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.setStrokeColor(color(accent, alpha: 0.78))
    ctx.setLineWidth(3.0)
    ctx.strokePath()
    ctx.restoreGState()

    // Inner symbol artwork unique to each of the 14 stages
    switch kind {
    case .sourceScan:
        // Radar rings + magnifying lens over code lines
        ctx.saveGState()
        ctx.setStrokeColor(color(Palette.cyanBright, alpha: 0.32))
        ctx.setLineWidth(2.0)
        ctx.strokeEllipse(in: CGRect(x: cx - 64, y: cy - 64, width: 128, height: 128))
        ctx.strokeEllipse(in: CGRect(x: cx - 42, y: cy - 42, width: 84, height: 84))
        ctx.restoreGState()
        drawRoundedBox(ctx, rect: CGRect(x: 78, y: 140, width: 72, height: 10), radius: 5, fill: color(Palette.iceWhite, alpha: 0.65), stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: 78, y: 120, width: 92, height: 10), radius: 5, fill: color(Palette.sapphireGlow, alpha: 0.80), stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: 78, y: 100, width: 60, height: 10), radius: 5, fill: color(Palette.cyanBright, alpha: 0.70), stroke: nil)
        // Lens handle + ring
        ctx.saveGState()
        ctx.setStrokeColor(Palette.iceWhite)
        ctx.setLineWidth(7.0); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 158, y: 98)); ctx.addLine(to: CGPoint(x: 184, y: 72))
        ctx.strokePath()
        ctx.setStrokeColor(Palette.cyanBright)
        ctx.setLineWidth(4.5)
        ctx.strokeEllipse(in: CGRect(x: 112, y: 94, width: 56, height: 56))
        ctx.restoreGState()

    case .sourcePlan:
        // Paired mapping nodes + whitelist shield
        let l1 = CGPoint(x: 82, y: 158), l2 = CGPoint(x: 82, y: 124), l3 = CGPoint(x: 82, y: 90)
        let r1 = CGPoint(x: 174, y: 158), r2 = CGPoint(x: 174, y: 124), r3 = CGPoint(x: 174, y: 90)
        ctx.saveGState()
        ctx.setStrokeColor(color(Palette.cyanBright, alpha: 0.75))
        ctx.setLineWidth(3.0)
        ctx.move(to: l1); ctx.addLine(to: r2)
        ctx.move(to: l2); ctx.addLine(to: r1)
        ctx.move(to: l3); ctx.addLine(to: r3)
        ctx.strokePath()
        ctx.restoreGState()
        for p in [l1, l2, l3] { drawNode(ctx, center: p, radius: 10, fill: Palette.sapphireGlow, stroke: Palette.iceWhite, lineWidth: 2) }
        for p in [r1, r2] { drawNode(ctx, center: p, radius: 10, fill: Palette.indigo, stroke: Palette.cyanBright, lineWidth: 2) }
        // Excluded/whitelisted lock dot on r3
        drawNode(ctx, center: r3, radius: 11, fill: Palette.emerald, stroke: Palette.iceWhite, lineWidth: 2)

    case .sourceTransform:
        // Code braces { } with curved swap arrows
        drawCodeBracePair(ctx, center: CGPoint(x: cx, y: cy + 4), width: 124, height: 96, strokeColor: Palette.iceWhite, lineWidth: 7.0)
        ctx.saveGState()
        ctx.setStrokeColor(Palette.cyanBright)
        ctx.setLineWidth(4.5); ctx.setLineCap(.round)
        ctx.addArc(center: CGPoint(x: cx, y: cy + 4), radius: 22, startAngle: 0.25, endAngle: .pi * 0.90, clockwise: false)
        ctx.strokePath()
        ctx.setStrokeColor(Palette.emeraldBright)
        ctx.addArc(center: CGPoint(x: cx, y: cy + 4), radius: 22, startAngle: .pi * 1.25, endAngle: .pi * 1.90, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()

    case .sourceStructure:
        // Control flow diamond + branching blocks
        let topBox = CGRect(x: cx - 26, y: 162, width: 52, height: 26)
        let leftBox = CGRect(x: 64, y: 104, width: 46, height: 26)
        let rightBox = CGRect(x: 146, y: 104, width: 46, height: 26)
        let botBox = CGRect(x: cx - 28, y: 60, width: 56, height: 26)

        ctx.saveGState()
        ctx.setStrokeColor(color(Palette.cyanBright, alpha: 0.75))
        ctx.setLineWidth(3.0)
        ctx.move(to: CGPoint(x: cx, y: 162)); ctx.addLine(to: CGPoint(x: 87, y: 130))
        ctx.move(to: CGPoint(x: cx, y: 162)); ctx.addLine(to: CGPoint(x: 169, y: 130))
        ctx.move(to: CGPoint(x: 87, y: 104)); ctx.addLine(to: CGPoint(x: cx, y: 86))
        ctx.move(to: CGPoint(x: 169, y: 104)); ctx.addLine(to: CGPoint(x: cx, y: 86))
        ctx.strokePath()
        ctx.restoreGState()

        drawRoundedBox(ctx, rect: topBox, radius: 7, fill: Palette.violet, stroke: Palette.iceWhite, lineWidth: 2)
        drawRoundedBox(ctx, rect: leftBox, radius: 7, fill: Palette.slateCard, stroke: Palette.cyanBright, lineWidth: 2)
        drawRoundedBox(ctx, rect: rightBox, radius: 7, fill: Palette.slateCard, stroke: Palette.sapphireGlow, lineWidth: 2)
        drawRoundedBox(ctx, rect: botBox, radius: 7, fill: Palette.emerald, stroke: Palette.iceWhite, lineWidth: 2)

    case .sourceVerify:
        // SQLite cylinder stack + shield checkmark
        for dy in [CGFloat(82), CGFloat(106), CGFloat(130)] {
            drawRoundedBox(ctx, rect: CGRect(x: 72, y: dy, width: 78, height: 20), radius: 8, fill: Palette.slateCard, stroke: Palette.cyanBright, lineWidth: 2)
        }
        let sh = shieldPath(center: CGPoint(x: 158, y: 132), width: 68, height: 80)
        ctx.saveGState()
        ctx.addPath(sh); ctx.setFillColor(Palette.obsidianDeep); ctx.fillPath()
        ctx.addPath(sh); ctx.setStrokeColor(Palette.emeraldBright); ctx.setLineWidth(3.0); ctx.strokePath()
        ctx.restoreGState()
        drawCheckmark(ctx, center: CGPoint(x: 158, y: 132), size: 28, color: Palette.emeraldBright, lineWidth: 4.5)

    case .ipaUnpack:
        // Open isometric package box + emerging Mach-O layer
        drawRoundedBox(ctx, rect: CGRect(x: 74, y: 74, width: 108, height: 74), radius: 14, fill: Palette.slateCard, stroke: Palette.cyanBright, lineWidth: 2.5)
        // Open top flaps
        ctx.saveGState()
        ctx.setStrokeColor(Palette.cyanBright)
        ctx.setLineWidth(3.5); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 74, y: 144)); ctx.addLine(to: CGPoint(x: 56, y: 168))
        ctx.move(to: CGPoint(x: 182, y: 144)); ctx.addLine(to: CGPoint(x: 200, y: 168))
        ctx.strokePath()
        ctx.restoreGState()
        // Emerging binary layer + upward arrow
        drawRoundedBox(ctx, rect: CGRect(x: 92, y: 126, width: 72, height: 42), radius: 9, fill: Palette.sapphire, stroke: Palette.iceWhite, lineWidth: 2)
        ctx.saveGState()
        ctx.setStrokeColor(Palette.emeraldBright); ctx.setLineWidth(4.0); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: cx, y: 154)); ctx.addLine(to: CGPoint(x: cx, y: 192))
        ctx.move(to: CGPoint(x: cx - 14, y: 178)); ctx.addLine(to: CGPoint(x: cx, y: 192)); ctx.addLine(to: CGPoint(x: cx + 14, y: 178))
        ctx.strokePath()
        ctx.restoreGState()

    case .ipaMapping:
        // Equal-length aligned bars + calibration ticks
        for (i, col) in [Palette.sapphireGlow, Palette.cyanBright, Palette.indigo, Palette.emeraldBright].enumerated() {
            let y = 166 - CGFloat(i) * 28
            drawRoundedBox(ctx, rect: CGRect(x: 68, y: y, width: 52, height: 14), radius: 5, fill: color(col, alpha: 0.85), stroke: Palette.iceWhite, lineWidth: 1.5)
            drawRoundedBox(ctx, rect: CGRect(x: 136, y: y, width: 52, height: 14), radius: 5, fill: color(col, alpha: 0.35), stroke: col, lineWidth: 2.0)
        }
        // Center equality bar
        ctx.saveGState()
        ctx.setStrokeColor(Palette.iceWhite); ctx.setLineWidth(2.5)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.move(to: CGPoint(x: cx, y: 74)); ctx.addLine(to: CGPoint(x: cx, y: 188))
        ctx.strokePath()
        ctx.restoreGState()

    case .ipaMacho:
        // Mach-O microchip with pins & hex patch bolt
        drawRoundedBox(ctx, rect: CGRect(x: 82, y: 82, width: 92, height: 92), radius: 16, fill: Palette.slateCard, stroke: Palette.violet, lineWidth: 3.0)
        // Pins around chip
        ctx.saveGState()
        ctx.setStrokeColor(Palette.cyanBright); ctx.setLineWidth(3.5); ctx.setLineCap(.round)
        for off in [-24.0, 0.0, 24.0] {
            ctx.move(to: CGPoint(x: cx + off, y: 174)); ctx.addLine(to: CGPoint(x: cx + off, y: 190))
            ctx.move(to: CGPoint(x: cx + off, y: 82)); ctx.addLine(to: CGPoint(x: cx + off, y: 66))
            ctx.move(to: CGPoint(x: 82, y: cy + off)); ctx.addLine(to: CGPoint(x: 66, y: cy + off))
            ctx.move(to: CGPoint(x: 174, y: cy + off)); ctx.addLine(to: CGPoint(x: 190, y: cy + off))
        }
        ctx.strokePath()
        ctx.restoreGState()
        // Inner binary slices
        drawRoundedBox(ctx, rect: CGRect(x: 98, y: 140, width: 60, height: 14), radius: 4, fill: Palette.cyanBright, stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: 98, y: 118, width: 60, height: 14), radius: 4, fill: Palette.violet, stroke: nil)
        drawRoundedBox(ctx, rect: CGRect(x: 98, y: 96, width: 60, height: 14), radius: 4, fill: Palette.emeraldBright, stroke: nil)

    case .ipaResources:
        // Layered image frame + mountain/sun + wave hash pulse
        drawRoundedBox(ctx, rect: CGRect(x: 70, y: 84, width: 116, height: 92), radius: 14, fill: Palette.slateCard, stroke: Palette.cyanBright, lineWidth: 2.5)
        drawNode(ctx, center: CGPoint(x: 100, y: 150), radius: 10, fill: Palette.amber)
        ctx.saveGState()
        ctx.setFillColor(color(Palette.sapphireGlow, alpha: 0.75))
        ctx.move(to: CGPoint(x: 82, y: 96))
        ctx.addLine(to: CGPoint(x: 112, y: 134))
        ctx.addLine(to: CGPoint(x: 134, y: 112))
        ctx.addLine(to: CGPoint(x: 154, y: 142))
        ctx.addLine(to: CGPoint(x: 174, y: 96))
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()
        // Hash wave badge
        drawNode(ctx, center: CGPoint(x: 174, y: 86), radius: 20, fill: Palette.indigo, stroke: Palette.iceWhite, lineWidth: 2.2)
        drawCodeBracePair(ctx, center: CGPoint(x: 174, y: 86), width: 22, height: 18, strokeColor: Palette.iceWhite, lineWidth: 2.5)

    case .ipaCodesign:
        // Ribbon tails behind seal
        ctx.saveGState()
        ctx.setStrokeColor(Palette.cyanBright); ctx.setLineWidth(7.0); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: cx - 18, y: 92)); ctx.addLine(to: CGPoint(x: cx - 30, y: 58))
        ctx.move(to: CGPoint(x: cx + 18, y: 92)); ctx.addLine(to: CGPoint(x: cx + 30, y: 58))
        ctx.strokePath()
        ctx.restoreGState()
        // Cryptographic rosette seal + inner ring + checkmark
        let sealHex = hexagonPath(center: CGPoint(x: cx, y: cy + 10), radius: 56, rotation: 0)
        let innerHex = hexagonPath(center: CGPoint(x: cx, y: cy + 10), radius: 44, rotation: 0)
        ctx.saveGState()
        ctx.addPath(sealHex); ctx.setFillColor(Palette.slateCard); ctx.fillPath()
        ctx.addPath(sealHex); ctx.setFillColor(color(Palette.emerald, alpha: 0.22)); ctx.fillPath()
        ctx.addPath(sealHex); ctx.setStrokeColor(Palette.emeraldBright); ctx.setLineWidth(3.4); ctx.strokePath()
        ctx.addPath(innerHex); ctx.setStrokeColor(color(Palette.iceWhite, alpha: 0.24)); ctx.setLineWidth(1.5); ctx.strokePath()
        ctx.restoreGState()
        drawCheckmark(ctx, center: CGPoint(x: cx, y: cy + 10), size: 42, color: Palette.iceWhite, lineWidth: 5.5)

    case .buildPrepare:
        // Blueprint checklist + scheme badge
        drawRoundedBox(ctx, rect: CGRect(x: 78, y: 68, width: 100, height: 120), radius: 14, fill: Palette.slateCard, stroke: Palette.sapphireGlow, lineWidth: 2.4)
        for i in 0..<3 {
            let y = 152 - CGFloat(i) * 30
            drawNode(ctx, center: CGPoint(x: 98, y: y + 5), radius: 6, fill: Palette.emeraldBright)
            drawRoundedBox(ctx, rect: CGRect(x: 112, y: y, width: 50, height: 10), radius: 4, fill: color(Palette.iceWhite, alpha: 0.72), stroke: nil)
        }

    case .buildArchive:
        // Interlocking build gears / cube inside archive tray
        let gearOuter = CGRect(x: cx - 44, y: cy - 44, width: 88, height: 88)
        ctx.saveGState()
        ctx.setStrokeColor(Palette.cyanBright); ctx.setLineWidth(8.0); ctx.setLineDash(phase: 0, lengths: [14, 9])
        ctx.strokeEllipse(in: gearOuter)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.setFillColor(Palette.slateCard)
        ctx.fillEllipse(in: CGRect(x: cx - 34, y: cy - 34, width: 68, height: 68))
        ctx.setStrokeColor(Palette.iceWhite); ctx.setLineWidth(2.6)
        ctx.strokeEllipse(in: CGRect(x: cx - 34, y: cy - 34, width: 68, height: 68))
        ctx.restoreGState()
        drawNode(ctx, center: CGPoint(x: cx, y: cy), radius: 14, fill: Palette.sapphire, stroke: Palette.cyanBright, lineWidth: 2.5)

    case .buildExport:
        // Archive box -> IPA + dSYM dual export arrow
        drawRoundedBox(ctx, rect: CGRect(x: 72, y: 66, width: 112, height: 48), radius: 12, fill: Palette.slateCard, stroke: Palette.cyanBright, lineWidth: 2.5)
        drawRoundedBox(ctx, rect: CGRect(x: 92, y: 84, width: 72, height: 12), radius: 4, fill: color(Palette.cyanBright, alpha: 0.55), stroke: nil)
        // Twin exported artifact badges
        drawRoundedBox(ctx, rect: CGRect(x: 72, y: 146, width: 42, height: 42), radius: 10, fill: color(Palette.sapphire, alpha: 0.35), stroke: Palette.sapphireGlow, lineWidth: 2.0)
        drawRoundedBox(ctx, rect: CGRect(x: 142, y: 146, width: 42, height: 42), radius: 10, fill: color(Palette.emerald, alpha: 0.30), stroke: Palette.emeraldBright, lineWidth: 2.0)
        // Center upward export arrow
        ctx.saveGState()
        ctx.setStrokeColor(Palette.emeraldBright); ctx.setLineWidth(5.5); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: cx, y: 108)); ctx.addLine(to: CGPoint(x: cx, y: 186))
        ctx.move(to: CGPoint(x: cx - 18, y: 168)); ctx.addLine(to: CGPoint(x: cx, y: 186)); ctx.addLine(to: CGPoint(x: cx + 18, y: 168))
        ctx.strokePath()
        ctx.restoreGState()

    case .buildVerify:
        // 4-gate shield grid with glowing emerald check
        let sh = shieldPath(center: CGPoint(x: cx, y: cy), width: 108, height: 124)
        ctx.saveGState()
        ctx.addPath(sh); ctx.setFillColor(color(Palette.emerald, alpha: 0.18)); ctx.fillPath()
        ctx.addPath(sh); ctx.setStrokeColor(Palette.emeraldBright); ctx.setLineWidth(3.2); ctx.strokePath()
        ctx.restoreGState()
        drawCheckmark(ctx, center: CGPoint(x: cx, y: cy + 2), size: 46, color: Palette.emeraldBright, lineWidth: 6.0)
    }

    try savePNG(ctx, to: url)
}

// MARK: - Main Execution

let scriptURL = URL(fileURLWithPath: #filePath)
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = repoRoot.appendingPathComponent("Resources", isDirectory: true)
let iconsetDir = resourcesDir.appendingPathComponent("AppIcon/ObfuscatorWorkbench.iconset", isDirectory: true)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon/ObfuscatorWorkbench.icns", isDirectory: false)
let visualDir = resourcesDir.appendingPathComponent("VisualAssets", isDirectory: true)

print("Generating visual assets under \(resourcesDir.path)...")

// 1. Generate all 10 .iconset PNGs
let iconSpecs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in iconSpecs {
    let ctx = makeRGBContext(width: px, height: px)
    drawAppIcon(in: ctx, size: CGFloat(px))
    try savePNG(ctx, to: iconsetDir.appendingPathComponent(filename))
}

// Compile .icns via /usr/bin/iconutil
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    throw NSError(domain: "AssetGen", code: Int(iconutil.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "iconutil failed with exit code \(iconutil.terminationStatus)"])
}

// 2. Brand app_logo.png (512x512)
do {
    let ctx = makeRGBContext(width: 512, height: 512)
    drawWorkbenchCube(in: ctx, center: CGPoint(x: 256, y: 256), size: 512)
    try savePNG(ctx, to: visualDir.appendingPathComponent("Brand/app_logo.png"))
}

if CommandLine.arguments.contains("--icon-only") {
    print("Generated the application icon and sidebar template.")
    exit(0)
}

// 3. Hero Illustrations
try renderHeroOnboarding(to: visualDir.appendingPathComponent("Heroes/hero_workbench_onboarding.png"))
try renderHeroPipelineOverview(to: visualDir.appendingPathComponent("Heroes/hero_pipeline_overview.png"))

// 4. Empty States
try renderEmptyState(.projectWorkspace, to: visualDir.appendingPathComponent("EmptyStates/empty_project_workspace.png"))
try renderEmptyState(.symbolScan, to: visualDir.appendingPathComponent("EmptyStates/empty_symbol_scan.png"))
try renderEmptyState(.auditReport, to: visualDir.appendingPathComponent("EmptyStates/empty_audit_report.png"))
try renderEmptyState(.snapshotsWhitelist, to: visualDir.appendingPathComponent("EmptyStates/empty_snapshots_whitelist.png"))

// 5. 14 Pipeline Stage Icons
for stage in StageAssetKind.allCases {
    try renderStageIcon(stage, to: visualDir.appendingPathComponent("PipelineStages/\(stage.rawValue).png"))
}

print("Generated \(iconSpecs.count) iconset PNGs, ObfuscatorWorkbench.icns, 1 brand logo, 2 heroes, 4 empty states, and \(StageAssetKind.allCases.count) stage icons.")
