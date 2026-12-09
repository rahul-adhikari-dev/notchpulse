// Renders the NotchPulse app icon.
//   swift scripts/make_icon.swift            -> Resources/AppIcon.png (1024 px) + Resources/AppIcon.icns
import AppKit
import CoreGraphics

let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.displayP3)!

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [
        CGFloat((hex >> 16) & 0xff) / 255, CGFloat((hex >> 8) & 0xff) / 255, CGFloat(hex & 0xff) / 255, a,
    ])!
}

func render() -> CGImage {
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Work top-down like a design tool.
    ctx.translateBy(x: 0, y: S)
    ctx.scaleBy(x: 1, y: -1)

    // Apple's macOS grid: 824 px body centred in 1024, leaving room for the shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.45))
    ctx.addPath(shape)
    ctx.setFillColor(color(0x15171C))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()

    // Graphite body: lighter at the top, like brushed aluminium in shadow.
    let bg = CGGradient(colorsSpace: cs, colors: [color(0x2B303B), color(0x171A21), color(0x0C0E12)] as CFArray,
                        locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.maxY), options: [])

    // Faint measurement grid, fading out towards the bottom.
    ctx.saveGState()
    let gridFade = CGGradient(colorsSpace: cs, colors: [color(0xFFFFFF, 0.035), color(0xFFFFFF, 0.0)] as CFArray,
                              locations: [0, 1])!
    let grid = CGMutablePath()
    var gy: CGFloat = 316
    while gy < body.maxY { grid.addRect(CGRect(x: body.minX, y: gy, width: body.width, height: 2)); gy += 96 }
    var gx: CGFloat = 176
    while gx < body.maxX { grid.addRect(CGRect(x: gx, y: body.minY, width: 2, height: body.height)); gx += 96 }
    ctx.addPath(grid)
    ctx.clip()
    ctx.drawLinearGradient(gridFade, start: CGPoint(x: 0, y: 260), end: CGPoint(x: 0, y: 900), options: [])
    ctx.restoreGState()

    // Soft cyan bloom behind the trace.
    let bloom = CGGradient(colorsSpace: cs, colors: [color(0x22D3EE, 0.20), color(0x22D3EE, 0)] as CFArray,
                           locations: [0, 1])!
    ctx.drawRadialGradient(bloom, startCenter: CGPoint(x: 560, y: 600), startRadius: 0,
                           endCenter: CGPoint(x: 560, y: 600), endRadius: 380, options: [])

    // The notch: a true cutout from the top edge, with concave flares where it meets the edge.
    let nw: CGFloat = 288, nh: CGFloat = 84, r: CGFloat = 38, f: CGFloat = 18
    let nx = S / 2 - nw / 2, ny = body.minY
    let notch = CGMutablePath()
    notch.move(to: CGPoint(x: nx - f, y: ny))
    notch.addQuadCurve(to: CGPoint(x: nx, y: ny + f), control: CGPoint(x: nx, y: ny))
    notch.addLine(to: CGPoint(x: nx, y: ny + nh - r))
    notch.addQuadCurve(to: CGPoint(x: nx + r, y: ny + nh), control: CGPoint(x: nx, y: ny + nh))
    notch.addLine(to: CGPoint(x: nx + nw - r, y: ny + nh))
    notch.addQuadCurve(to: CGPoint(x: nx + nw, y: ny + nh - r), control: CGPoint(x: nx + nw, y: ny + nh))
    notch.addLine(to: CGPoint(x: nx + nw, y: ny + f))
    notch.addQuadCurve(to: CGPoint(x: nx + nw + f, y: ny), control: CGPoint(x: nx + nw, y: ny))
    notch.closeSubpath()
    ctx.addPath(notch)
    ctx.setFillColor(color(0x000000))
    ctx.fillPath()
    // Tiny camera lens, as on the real thing.
    ctx.setFillColor(color(0x1B2430))
    ctx.fillEllipse(in: CGRect(x: S / 2 - 11, y: ny + 31, width: 22, height: 22))
    ctx.setFillColor(color(0x3B4A5E, 0.9))
    ctx.fillEllipse(in: CGRect(x: S / 2 - 4, y: ny + 38, width: 8, height: 8))

    // Pulse trace: a crisp QRS complex, fading in from the left like an oscilloscope sweep.
    let base: CGFloat = 612
    let pts: [CGPoint] = [
        CGPoint(x: 196, y: base), CGPoint(x: 372, y: base),
        CGPoint(x: 404, y: base - 34), CGPoint(x: 432, y: base),
        CGPoint(x: 458, y: base),
        CGPoint(x: 512, y: base - 236),       // R peak
        CGPoint(x: 574, y: base + 128),       // S dip
        CGPoint(x: 612, y: base),
        CGPoint(x: 764, y: base),
    ]
    let trace = CGMutablePath()
    trace.addLines(between: pts)
    let strokeW: CGFloat = 27

    func strokeTrace(width: CGFloat, alphaScale: CGFloat) {
        ctx.saveGState()
        ctx.addPath(trace)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setMiterLimit(2)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let g = CGGradient(colorsSpace: cs, colors: [
            color(0x34D399, 0.0), color(0x34D399, 0.55 * alphaScale),
            color(0x2DD4BF, 1.0 * alphaScale), color(0x22D3EE, 1.0 * alphaScale),
        ] as CFArray, locations: [0, 0.22, 0.5, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 180, y: 0), end: CGPoint(x: 790, y: 0), options: [])
        ctx.restoreGState()
    }

    // Glow pass, then the crisp line on top.
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 34, color: color(0x22D3EE, 0.75))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    strokeTrace(width: strokeW, alphaScale: 0.6)
    ctx.endTransparencyLayer()
    ctx.restoreGState()
    strokeTrace(width: strokeW, alphaScale: 1)

    // Live head: a bright dot with a halo.
    let head = CGPoint(x: 800, y: base)
    let halo = CGGradient(colorsSpace: cs, colors: [color(0x67E8F9, 0.55), color(0x22D3EE, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(halo, startCenter: head, startRadius: 0, endCenter: head, endRadius: 70, options: [])
    ctx.setFillColor(color(0xE6FCFF))
    ctx.fillEllipse(in: CGRect(x: head.x - 22, y: head.y - 22, width: 44, height: 44))

    // Hairline highlight on the top edge for a glassy bevel.
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.setLineWidth(3)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let rim = CGGradient(colorsSpace: cs, colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0.0)] as CFArray,
                         locations: [0, 0.45])!
    ctx.drawLinearGradient(rim, start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.maxY), options: [])
    ctx.restoreGState()

    return ctx.makeImage()!
}

func writePNG(_ img: CGImage, size: Int, to url: URL) {
    let rep: NSBitmapImageRep
    if size == Int(S) {
        rep = NSBitmapImageRep(cgImage: img)
    } else {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: size, height: size))
        rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    }
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resources = root.appendingPathComponent("Resources")
let img = render()
writePNG(img, size: 1024, to: resources.appendingPathComponent("AppIcon.png"))

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    writePNG(img, size: base, to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    writePNG(img, size: base * 2, to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try! p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.png and AppIcon.icns" : "iconutil failed")
