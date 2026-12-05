#!/usr/bin/env swift
// Renders the RouteFM app icon into Apps/Shared/Assets.xcassets/AppIcon.appiconset.
// Usage: swift scripts/render-icon.swift [output-dir]
//
// The mark: a folder on a two-tone tile (the two panes). The folder is split by an S into an
// indigo and a white half, and an amber route carries a file from one half to the other.

import AppKit
import CoreGraphics

let outputDir = CommandLine.arguments.dropFirst().first
    ?? "Apps/Shared/Assets.xcassets/AppIcon.appiconset"

enum Brand {
    static let indigoTop = CGColor(srgbRed: 0.333, green: 0.392, blue: 1.000, alpha: 1)   // #5564FF
    static let indigoBottom = CGColor(srgbRed: 0.106, green: 0.110, blue: 0.369, alpha: 1) // #1B1C5E
    static let amber = CGColor(srgbRed: 1.000, green: 0.702, blue: 0.251, alpha: 1)        // #FFB340
    static let amberDeep = CGColor(srgbRed: 1.000, green: 0.553, blue: 0.157, alpha: 1)    // #FF8D28
    static let paleTop = CGColor(srgbRed: 0.800, green: 0.851, blue: 1.000, alpha: 1)      // #CCD9FF
    static let pale = CGColor(srgbRed: 0.620, green: 0.702, blue: 1.000, alpha: 1)         // #9EB3FF
    static let folderBack = CGColor(srgbRed: 0.780, green: 0.820, blue: 0.950, alpha: 1)   // #C7D1F2
}

/// Apple's continuous-corner squircle, as a superellipse.
func squircle(in rect: CGRect, exponent n: CGFloat = 4.2) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = pow(abs(c), 2 / n) * a * (c < 0 ? -1 : 1)
        let y = pow(abs(s), 2 / n) * b * (s < 0 ? -1 : 1)
        let p = CGPoint(x: rect.midX + x, y: rect.midY + y)
        i == 0 ? path.move(to: p) : path.addLine(to: p)
    }
    path.closeSubpath()
    return path
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations)!
}

func white(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha) }

/// The icon's colours: the light (default) icon, and iOS's dark appearance.
struct Palette {
    var tileTop, tileBottom, paleTop, pale, folderBack, paper, ink, amber, amberDeep: CGColor

    static let light = Palette(tileTop: Brand.indigoTop, tileBottom: Brand.indigoBottom, paleTop: Brand.paleTop, pale: Brand.pale,
                               folderBack: Brand.folderBack, paper: white(0.97), ink: Brand.indigoBottom,
                               amber: Brand.amber, amberDeep: Brand.amberDeep)

    /// Same two tones, dimmed, so the icon sits with the dark Home Screen.
    static let dark = Palette(tileTop: srgb(0x1E2063), tileBottom: srgb(0x0B0C26), paleTop: srgb(0x4A53B8), pale: srgb(0x363D96),
                              folderBack: srgb(0x8890C8), paper: srgb(0xE6E9F7), ink: srgb(0x0E0F2E),
                              amber: Brand.amber, amberDeep: Brand.amberDeep)
}

func srgb(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// Draws the artwork into `body` (a square). Coordinates are top-left based (the context is flipped).
func drawMark(_ ctx: CGContext, body: CGRect, clip: CGPath?, palette pal: Palette = .light) {
    let s = body.width
    func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: body.minX + x * s, y: body.minY + y * s) }
    func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: body.minX + x * s, y: body.minY + y * s, width: w * s, height: h * s)
    }

    ctx.saveGState()
    if let clip { ctx.addPath(clip); ctx.clip() }

    // Tile: a pale left pane and an indigo right pane.
    ctx.drawLinearGradient(gradient([pal.tileTop, pal.tileBottom], [0, 1]),
                           start: P(0.5, 0), end: P(0.5, 1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.saveGState()
    ctx.clip(to: R(0, 0, 0.5, 1))
    ctx.drawLinearGradient(gradient([pal.paleTop, pal.pale], [0, 1]),
                           start: P(0.5, 0), end: P(0.5, 1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // Folder: the back with its tab, then the front.
    let back = CGMutablePath()
    back.addRoundedRect(in: R(0.17, 0.30, 0.66, 0.46), cornerWidth: 0.05 * s, cornerHeight: 0.05 * s)
    back.addRoundedRect(in: R(0.17, 0.25, 0.25, 0.12), cornerWidth: 0.04 * s, cornerHeight: 0.04 * s)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 0.015 * s), blur: 0.045 * s, color: CGColor(srgbRed: 0.05, green: 0.05, blue: 0.25, alpha: 0.45))
    ctx.addPath(back); ctx.setFillColor(pal.folderBack); ctx.fillPath()
    ctx.restoreGState()

    // The front is split by an S (point-symmetric about its centre) into an indigo and a white half.
    let front = R(0.17, 0.355, 0.66, 0.405)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: front, cornerWidth: 0.05 * s, cornerHeight: 0.05 * s, transform: nil)); ctx.clip()
    ctx.setFillColor(pal.paper); ctx.fill(front)
    let dark = CGMutablePath()
    dark.move(to: P(0.17, 0.355)); dark.addLine(to: P(0.44, 0.355))
    dark.addCurve(to: P(0.56, 0.76), control1: P(0.66, 0.43), control2: P(0.34, 0.685))
    dark.addLine(to: P(0.17, 0.76)); dark.closeSubpath()
    ctx.addPath(dark); ctx.setFillColor(pal.ink); ctx.fillPath()
    ctx.restoreGState()

    // The route: from a dot in the indigo half to one in the white half, following the S.
    let start = P(0.33, 0.48), end = P(0.67, 0.635)
    let route = CGMutablePath()
    route.move(to: start)
    route.addCurve(to: end, control1: P(0.60, 0.40), control2: P(0.40, 0.715))
    let width = 0.036 * s
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 0.02 * s, color: CGColor(srgbRed: 1, green: 0.6, blue: 0.15, alpha: 0.6))
    ctx.addPath(route); ctx.setLineWidth(width); ctx.setLineCap(.round)
    ctx.setStrokeColor(pal.amber); ctx.strokePath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(route.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)); ctx.clip()
    ctx.drawLinearGradient(gradient([pal.amber, pal.amberDeep], [0, 1]), start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
    for (point, color) in [(start, pal.amber), (end, pal.amberDeep)] {
        let r = 0.05 * s
        ctx.addEllipse(in: CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r))
        ctx.setFillColor(color); ctx.fillPath()
    }

    // Glass rim on the whole tile.
    if let clip {
        ctx.addPath(clip)
        ctx.setStrokeColor(white(0.25)); ctx.setLineWidth(0.008 * s); ctx.strokePath()
    }
    ctx.restoreGState()
}

func render(size: Int, mac: Bool, palette: Palette = .light) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: (mac ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast).rawValue)!
    let scale = CGFloat(size) / 1024
    ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: scale, y: -scale)
    ctx.interpolationQuality = .high
    if mac {
        // macOS grid: 824pt tile centred on 1024 with a soft drop shadow.
        let body = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = squircle(in: body)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 22, color: CGColor(gray: 0, alpha: 0.35))
        ctx.addPath(shape); ctx.setFillColor(Brand.indigoBottom); ctx.fillPath()
        ctx.restoreGState()
        drawMark(ctx, body: body, clip: shape)
    } else {
        // iOS: full bleed, opaque; the system applies the mask.
        drawMark(ctx, body: CGRect(x: 0, y: 0, width: 1024, height: 1024), clip: nil, palette: palette)
    }
    return ctx.makeImage()!
}

func write(_ image: CGImage, to name: String) {
    let url = URL(filePath: outputDir).appending(path: name)
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote \(url.path)")
}

/// iOS's tinted appearance: a grayscale image the system colours with the user's tint.
func grayscale(_ image: CGImage) -> CGImage {
    let gray = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    gray.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return gray.makeImage()!
}

write(render(size: 1024, mac: false), to: "icon-ios-1024.png")
write(render(size: 1024, mac: false, palette: .dark), to: "icon-ios-1024-dark.png")
write(grayscale(render(size: 1024, mac: false, palette: .dark)), to: "icon-ios-1024-tinted.png")
for size in [16, 32, 64, 128, 256, 512, 1024] {
    write(render(size: size, mac: true), to: "icon-mac-\(size).png")
}
