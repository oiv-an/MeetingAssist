import AppKit
import Foundation

let output = URL(fileURLWithPath: CommandLine.arguments[1])
guard output.pathExtension == "iconset" else { exit(1) }
if FileManager.default.fileExists(atPath: output.path) {
    try FileManager.default.removeItem(at: output)
}
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for nominal in [16, 32, 128, 256, 512] {
  for density in [1, 2] {
    let side = nominal * density
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap) else { exit(1) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let scale = CGFloat(side) / 1024
    let transform = NSAffineTransform()
    transform.scale(by: scale); transform.concat()
    NSColor(red: 0.075, green: 0.10, blue: 0.13, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896), xRadius: 205, yRadius: 205).fill()
    NSColor(red: 0.40, green: 0.88, blue: 0.73, alpha: 1).setFill()
    let heights: [CGFloat] = [150, 300, 470, 300, 150]
    for (index, height) in heights.enumerated() {
        NSBezierPath(roundedRect: NSRect(x: 272 + CGFloat(index) * 98, y: 535 - height / 2,
            width: 58, height: height), xRadius: 29, yRadius: 29).fill()
    }
    NSColor.white.withAlphaComponent(0.9).setFill()
    NSBezierPath(roundedRect: NSRect(x: 302, y: 220, width: 420, height: 32), xRadius: 16, yRadius: 16).fill()
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
    let name = "icon_\(nominal)x\(nominal)\(density == 2 ? "@2x" : "").png"
    try png.write(to: output.appendingPathComponent(name))
  }
}
