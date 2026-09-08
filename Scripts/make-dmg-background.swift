import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: swift Scripts/make-dmg-background.swift output-directory\n", stderr)
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let width = 680, height = 460
let ink = NSColor(red: 0.10, green: 0.15, blue: 0.20, alpha: 1)
let secondary = NSColor(red: 0.34, green: 0.40, blue: 0.45, alpha: 1)
let accent = NSColor(red: 0.12, green: 0.52, blue: 0.44, alpha: 1)

func text(_ value: String, top: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    (value as NSString).draw(in: NSRect(x: 32, y: CGFloat(height) - top - 34, width: 616, height: 34),
        withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                         .foregroundColor: color, .paragraphStyle: style])
}

for density in [1, 2] {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * density,
        pixelsHigh: height * density, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap) else { exit(1) }
    bitmap.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(density)); transform.concat()

    let bounds = NSRect(x: 0, y: 0, width: width, height: height)
    NSGradient(starting: NSColor(red: 0.91, green: 0.96, blue: 0.95, alpha: 1),
               ending: NSColor(red: 0.97, green: 0.98, blue: 0.99, alpha: 1))!
        .draw(in: bounds, angle: 90)

    text("MeetingAssist", top: 33, size: 28, weight: .semibold, color: ink)
    text("Перетащите приложение в «Программы»", top: 80, size: 17, weight: .medium, color: secondary)

    // Finder supplies the real draggable icons. The background only explains the action.
    let arrowY = CGFloat(height - 210)
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 302, y: arrowY)); arrow.line(to: NSPoint(x: 378, y: arrowY))
    arrow.move(to: NSPoint(x: 362, y: arrowY + 15))
    arrow.line(to: NSPoint(x: 378, y: arrowY))
    arrow.line(to: NSPoint(x: 362, y: arrowY - 15))
    arrow.lineWidth = 4; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
    accent.setStroke(); arrow.stroke()

    text("Затем откройте MeetingAssist из папки «Программы».",
         top: 337, size: 13, weight: .regular, color: secondary)
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
    try png.write(to: output.appendingPathComponent(density == 1 ? "installer.png" : "installer@2x.png"))
}
