// Draws Relay's app icon and writes Resources/AppIcon.icns.
// Run: swift scripts/make-icon.swift
import AppKit

func draw(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size
    // macOS icon grid: the rounded square sits inside a ~10% margin.
    let box = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let shape = NSBezierPath(roundedRect: box, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    shadow.shadowBlurRadius = s * 0.025
    shadow.set()
    NSGradient(starting: NSColor(red: 0.20, green: 0.40, blue: 0.27, alpha: 1),
               ending: NSColor(red: 0.09, green: 0.21, blue: 0.14, alpha: 1))!.draw(in: shape, angle: -90)
    NSGraphicsContext.current?.restoreGraphicsState()
    // Signal arcs: information arriving while you look elsewhere.
    let lime = NSColor(red: 0.86, green: 0.93, blue: 0.70, alpha: 1)
    NSGraphicsContext.current?.saveGraphicsState()
    shape.addClip()
    for (i, r) in [0.1, 0.17].enumerated() {
        let arc = NSBezierPath()
        arc.appendArc(withCenter: NSPoint(x: s * 0.64, y: s * 0.64), radius: s * r, startAngle: -5, endAngle: 95)
        arc.lineWidth = s * 0.035
        arc.lineCapStyle = .round
        lime.withAlphaComponent(i == 0 ? 0.85 : 0.5).setStroke()
        arc.stroke()
    }
    lime.setFill()
    NSBezierPath(ovalIn: NSRect(x: s * 0.61, y: s * 0.61, width: s * 0.06, height: s * 0.06)).fill()
    NSGraphicsContext.current?.restoreGraphicsState()
    // The Relay "r".
    let font = NSFontManager.shared.convert(NSFont(name: "Georgia-Bold", size: s * 0.58) ?? .boldSystemFont(ofSize: s * 0.58),
                                            toHaveTrait: .italicFontMask)
    let text = NSAttributedString(string: "r", attributes: [.font: font, .foregroundColor: lime])
    let size = text.size()
    text.draw(at: NSPoint(x: s * 0.42 - size.width / 2, y: s * 0.16))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try draw(size: CGFloat(base * scale)).representation(using: .png, properties: [:])!
            .write(to: iconset.appendingPathComponent(name))
    }
}
let out = root.appendingPathComponent("Resources/AppIcon.icns")
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "Wrote \(out.path)" : "iconutil failed")
