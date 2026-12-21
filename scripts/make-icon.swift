import AppKit

let size = 1024
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
rep.size = NSSize(width: size, height: size)

guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx

let bounds = NSRect(x: 0, y: 0, width: size, height: size)
let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 72, dy: 72), xRadius: 190, yRadius: 190)
let gradient = NSGradient(
    starting: NSColor(calibratedRed: 0.20, green: 0.47, blue: 0.98, alpha: 1),
    ending: NSColor(calibratedRed: 0.08, green: 0.22, blue: 0.62, alpha: 1))
gradient?.draw(in: card, angle: -90)

NSColor.white.setStroke()
let stem = NSBezierPath()
stem.move(to: NSPoint(x: 512, y: 660))
stem.line(to: NSPoint(x: 512, y: 400))
stem.lineWidth = 66
stem.lineCapStyle = .round
stem.stroke()

let head = NSBezierPath()
head.move(to: NSPoint(x: 376, y: 505))
head.line(to: NSPoint(x: 512, y: 368))
head.line(to: NSPoint(x: 648, y: 505))
head.lineWidth = 66
head.lineCapStyle = .round
head.lineJoinStyle = .round
head.stroke()

let tray = NSBezierPath(roundedRect: NSRect(x: 292, y: 232, width: 440, height: 68), xRadius: 34, yRadius: 34)
NSColor.white.withAlphaComponent(0.94).setFill()
tray.fill()

NSGraphicsContext.restoreGraphicsState()

guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
let out = URL(fileURLWithPath: "Resources/icon-1024.png")
do {
    try data.write(to: out)
    print("wrote \(out.path)")
} catch {
    fputs("failed to write icon: \(error)\n", stderr)
    exit(1)
}
