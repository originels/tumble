// Draws every Tumble picture from the same few shapes (docs/brand/COLORS.md):
//   swiftc -O scripts/brand/make_brand.swift -o /tmp/make_brand && /tmp/make_brand .
// Writes mac/Resources/AppIcon.icns, windows/assets/tumble.ico, scripts/dmg/background.tiff,
// docs/brand/icon-1024.png, docs/brand/banner.png and docs/brand/social.png.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")

// MARK: palette and type

func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: a)
}
let blueprint = hex(0x0B2A6F), night = hex(0x061A47), line = hex(0xFFFFFF), haze = hex(0xC9D8FF), yellow = hex(0xFFD23F)

func sans(_ size: CGFloat, _ weight: NSFont.Weight = .bold) -> NSFont {
    NSFont(name: weight == .bold ? "IBMPlexSans-Bold" : "IBMPlexSans", size: size) ?? .systemFont(ofSize: size, weight: weight)
}
func mono(_ size: CGFloat) -> NSFont {
    NSFont(name: "IBMPlexMono", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
}

// MARK: drawing helpers (top-left origin)

/// A bitmap of `w`×`h` points at `scale`, drawn with y going down.
func picture(_ w: CGFloat, _ h: CGFloat, scale: CGFloat = 1, _ draw: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w * scale), pixelsHigh: Int(h * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: w, height: h)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.cgContext.translateBy(x: 0, y: h)
    context.cgContext.scaleBy(x: 1, y: -1)
    context.imageInterpolation = .high
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func write(_ rep: NSBitmapImageRep, _ path: String) {
    let url = root.appendingPathComponent(path)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

/// Text drawn in the flipped context, `y` = top of the line.
func text(_ s: String, _ font: NSFont, _ color: NSColor, x: CGFloat, y: CGFloat, width: CGFloat? = nil,
          align: NSTextAlignment = .left, kern: CGFloat = 0) {
    let p = NSMutableParagraphStyle(); p.alignment = align
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: p, .kern: kern]
    let string = NSAttributedString(string: s, attributes: attrs)
    let w = width ?? string.size().width + 4
    NSGraphicsContext.saveGraphicsState()
    // Undo the flip locally so the glyphs stand upright.
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.translateBy(x: x, y: y + font.ascender - font.descender)
    ctx.scaleBy(x: 1, y: -1)
    string.draw(with: NSRect(x: 0, y: -font.descender, width: w, height: font.ascender - font.descender + 4),
                options: [.usesLineFragmentOrigin])
    NSGraphicsContext.restoreGraphicsState()
}

func grid(_ rect: NSRect, step: CGFloat, alpha: CGFloat = 0.07, width: CGFloat = 1) {
    let path = NSBezierPath()
    var x = rect.minX
    while x <= rect.maxX { path.move(to: NSPoint(x: x, y: rect.minY)); path.line(to: NSPoint(x: x, y: rect.maxY)); x += step }
    var y = rect.minY
    while y <= rect.maxY { path.move(to: NSPoint(x: rect.minX, y: y)); path.line(to: NSPoint(x: rect.maxX, y: y)); y += step }
    path.lineWidth = width
    line.withAlphaComponent(alpha).setStroke()
    path.stroke()
}

/// The mark: a wireframe cube with dashed hidden edges, and the yellow "tumble" arc.
/// Drawn in a 100×100 box at `origin`, scaled by `s`. `boost` thickens lines for small icons.
func mark(at origin: NSPoint, scale s: CGFloat, boost: CGFloat = 1, cubeColor: NSColor = line, accent: NSColor = yellow,
          hidden: Bool = true) {
    func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: origin.x + x * s, y: origin.y + y * s) }
    if hidden {
        let dashed = NSBezierPath()
        dashed.move(to: p(50, 18)); dashed.line(to: p(50, 52))
        dashed.move(to: p(20, 69)); dashed.line(to: p(50, 52))
        dashed.move(to: p(80, 69)); dashed.line(to: p(50, 52))
        dashed.lineWidth = 2.2 * s * boost
        dashed.setLineDash([3 * s, 3 * s], count: 2, phase: 0)
        accent.setStroke(); dashed.stroke()
    }
    let cube = NSBezierPath()
    cube.move(to: p(50, 18)); cube.line(to: p(80, 35)); cube.line(to: p(80, 69)); cube.line(to: p(50, 86))
    cube.line(to: p(20, 69)); cube.line(to: p(20, 35)); cube.close()
    cube.move(to: p(20, 35)); cube.line(to: p(50, 52)); cube.line(to: p(80, 35))
    cube.move(to: p(50, 52)); cube.line(to: p(50, 86))
    cube.lineWidth = 2.6 * s * boost; cube.lineJoinStyle = .round; cube.lineCapStyle = .round
    cubeColor.setStroke(); cube.stroke()
    // Quarter circle from the left (8, 50) down to the bottom (50, 92), centre (50, 50).
    let arc = NSBezierPath()
    arc.appendArc(withCenter: p(50, 50), radius: 42 * s, startAngle: 180, endAngle: 90, clockwise: true)
    let head = NSBezierPath()
    head.move(to: p(43, 87)); head.line(to: p(50, 92)); head.line(to: p(44, 98))
    for path in [arc, head] {
        path.lineWidth = 3 * s * boost; path.lineCapStyle = .round; path.lineJoinStyle = .round
        accent.setStroke(); path.stroke()
    }
}

/// The app icon tile at `size` points: Big Sur grid (824 of 1024, radius 185).
func icon(_ size: CGFloat, scale: CGFloat = 1, macTile: Bool = true) -> NSBitmapImageRep {
    picture(size, size, scale: scale) {
        let k = size / 1024
        let inset: CGFloat = macTile ? 100 : 40
        let tile = NSRect(x: inset * k, y: inset * k, width: (1024 - 2 * inset) * k, height: (1024 - 2 * inset) * k)
        let radius = (macTile ? 185 : 170) * k
        let shape = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)
        blueprint.setFill(); shape.fill()
        let px = size * scale
        if px >= 64 {
            NSGraphicsContext.saveGraphicsState(); shape.addClip()
            grid(tile, step: tile.width / 16, alpha: 0.09, width: max(1 / scale, 2 * k))
            NSGraphicsContext.restoreGraphicsState()
        }
        let border = NSBezierPath(roundedRect: tile.insetBy(dx: 3 * k, dy: 3 * k), xRadius: radius - 3 * k, yRadius: radius - 3 * k)
        border.lineWidth = max(6 * k, 1 / scale); line.withAlphaComponent(0.35).setStroke(); border.stroke()
        // Small icons: thicker lines, no dashes (they turn to mush below ~48 px).
        let boost: CGFloat = px <= 32 ? 1.9 : px <= 64 ? 1.4 : 1
        let markSize = tile.width * 0.75
        mark(at: NSPoint(x: tile.midX - markSize / 2, y: tile.midY - markSize / 2 + markSize * 0.02),
             scale: markSize / 100, boost: boost, hidden: px > 32)
    }
}

// MARK: app icons

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("Tumble.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] as [CGFloat] {
    for scale in [1, 2] as [CGFloat] {
        let name = "icon_\(Int(base))x\(Int(base))\(scale == 2 ? "@2x" : "").png"
        try! icon(base, scale: scale).representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
let icns = root.appendingPathComponent("mac/Resources/AppIcon.icns")
try? FileManager.default.createDirectory(at: icns.deletingLastPathComponent(), withIntermediateDirectories: true)
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try! iconutil.run(); iconutil.waitUntilExit()
write(icon(1024), "docs/brand/icon-1024.png")
write(icon(512, macTile: false), "docs/brand/icon-square-512.png")

// Windows .ico: PNG entries, from 16 to 256 px. Windows tiles are squarer, with less margin.
do {
    let sizes = [16, 24, 32, 48, 64, 128, 256]
    let pngs = sizes.map { icon(CGFloat($0), macTile: false).representation(using: .png, properties: [:])! }
    var ico = Data([0, 0, 1, 0, UInt8(sizes.count), 0])
    var offset = 6 + 16 * sizes.count
    for (size, png) in zip(sizes, pngs) {
        let b = UInt8(size >= 256 ? 0 : size)
        ico += [b, b, 0, 0, 1, 0, 32, 0]
        ico += withUnsafeBytes(of: UInt32(png.count).littleEndian) { Data($0) }
        ico += withUnsafeBytes(of: UInt32(offset).littleEndian) { Data($0) }
        offset += png.count
    }
    for png in pngs { ico += png }
    let url = root.appendingPathComponent("windows/assets/tumble.ico")
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! ico.write(to: url)
}

// MARK: DMG window, 640 × 400 points: Tumble.app at (170, 215), Applications at (470, 215)

func dmg(scale: CGFloat) -> NSBitmapImageRep {
    picture(640, 400, scale: scale) {
        blueprint.setFill(); NSRect(x: 0, y: 0, width: 640, height: 400).fill()
        grid(NSRect(x: 0, y: 0, width: 640, height: 400), step: 24, alpha: 0.07, width: 1 / scale)
        text("Drag Tumble to Applications", sans(24), line, x: 0, y: 52, width: 640, align: .center, kern: -0.3)

        // A dimension line between the two icons, the way a drawing marks a distance.
        let y: CGFloat = 196
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: 252, y: y)); arrow.line(to: NSPoint(x: 386, y: y))
        arrow.move(to: NSPoint(x: 252, y: y - 9)); arrow.line(to: NSPoint(x: 252, y: y + 9))
        arrow.move(to: NSPoint(x: 374, y: y - 8)); arrow.line(to: NSPoint(x: 388, y: y)); arrow.line(to: NSPoint(x: 374, y: y + 8))
        arrow.lineWidth = 2.5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
        yellow.setStroke(); arrow.stroke()
        text("drag", mono(11), yellow, x: 252, y: y + 10, width: 136, align: .center)

        // Finder writes the icon names in black here: give them pale tags, like labels on a drawing.
        for cx in [170, 470] as [CGFloat] {
            let tag = NSBezierPath(roundedRect: NSRect(x: cx - 66, y: 278, width: 132, height: 22), xRadius: 4, yRadius: 4)
            haze.setFill(); tag.fill()
        }
        text("fig. 1  Then select a 3D file in Finder and press space.", mono(12), haze, x: 0, y: 326, width: 640, align: .center)
        text("originels.github.io/tumble", mono(11), haze.withAlphaComponent(0.7), x: 0, y: 358, width: 640, align: .center)
    }
}
do {
    let dir = FileManager.default.temporaryDirectory
    let one = dir.appendingPathComponent("tumble-bg.png"), two = dir.appendingPathComponent("tumble-bg@2x.png")
    try! dmg(scale: 1).representation(using: .png, properties: [:])!.write(to: one)
    try! dmg(scale: 2).representation(using: .png, properties: [:])!.write(to: two)
    write(dmg(scale: 2), "docs/brand/dmg-preview.png")
    let out = root.appendingPathComponent("scripts/dmg/background.tiff")
    try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
    let tiff = Process()
    tiff.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
    tiff.arguments = ["-cathidpicheck", one.path, two.path, "-out", out.path]
    tiff.standardError = FileHandle.nullDevice
    try! tiff.run(); tiff.waitUntilExit()
}

// MARK: README banner (1600 × 520) and social preview (1280 × 640)

func banner(_ w: CGFloat, _ h: CGFloat, iconSize: CGFloat, title: CGFloat) -> NSBitmapImageRep {
    picture(w, h, scale: 1) {
        blueprint.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        grid(NSRect(x: 0, y: 0, width: w, height: h), step: 32, alpha: 0.07)
        let left = w * 0.08
        let markBox = iconSize
        mark(at: NSPoint(x: left, y: (h - markBox) / 2), scale: markBox / 100, boost: 1.1)
        let tx = left + markBox + w * 0.04
        text("Tumble", sans(title), line, x: tx, y: h / 2 - title * 0.92, kern: -title * 0.025)
        text("See your 3D files without opening them.", sans(title * 0.3, .regular), line, x: tx, y: h / 2 + title * 0.25)
        text(".blend   .fbx   .glb   .gltf   ·   Mac & Windows · free", mono(title * 0.2), yellow, x: tx, y: h / 2 + title * 0.75)
    }
}
write(banner(1600, 520, iconSize: 300, title: 120), "docs/brand/banner.png")
write(banner(1280, 640, iconSize: 300, title: 104), "docs/brand/social.png")
print("brand pictures written")

// MARK: README picture of the sample thumbnails (needs docs/assets/models/*.png, from `Tumble --render`)

do {
    let names = ["crate.glb", "gold-knot.gltf", "torus-knot.stl", "pebble.ply"]
    let images = names.map { NSImage(contentsOf: root.appendingPathComponent("docs/assets/models/\(($0 as NSString).deletingPathExtension).png")) }
    if images.allSatisfy({ $0 != nil }) {
        write(picture(1600, 520, scale: 1) {
            blueprint.setFill(); NSRect(x: 0, y: 0, width: 1600, height: 520).fill()
            grid(NSRect(x: 0, y: 0, width: 1600, height: 520), step: 32, alpha: 0.07)
            text("fig. 1  Finder, with Tumble", mono(22), haze, x: 80, y: 44)
            for (i, (name, image)) in zip(names, images).enumerated() {
                let x = 80 + CGFloat(i) * 370
                NSGraphicsContext.saveGraphicsState()
                let ctx = NSGraphicsContext.current!.cgContext
                ctx.translateBy(x: x + 25, y: 110 + 300); ctx.scaleBy(x: 1, y: -1)
                image!.draw(in: NSRect(x: 0, y: 0, width: 300, height: 300))
                NSGraphicsContext.restoreGraphicsState()
                text(name, mono(24), line, x: x, y: 432, width: 350, align: .center)
            }
        }, "docs/brand/finder.png")
    }
}
