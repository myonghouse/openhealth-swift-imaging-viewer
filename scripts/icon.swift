import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = points * scale
    let image = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.current = ctx
    let factor = CGFloat(n) / 1024
    ctx.cgContext.scaleBy(x: factor, y: factor)
    let tile = NSBezierPath(
      roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840), xRadius: 190, yRadius: 190)
    let gradient = NSGradient(
      starting: NSColor(srgbRed: 0.16, green: 0.29, blue: 0.41, alpha: 1),
      ending: NSColor(srgbRed: 0.02, green: 0.06, blue: 0.13, alpha: 1))!
    gradient.draw(in: tile, angle: -55)
    for i in 0...2 {
      let layer = NSBezierPath()
      let y = CGFloat(375 + i * 140)
      layer.move(to: CGPoint(x: 220, y: y))
      layer.line(to: CGPoint(x: 512, y: y + 154))
      layer.line(to: CGPoint(x: 804, y: y))
      layer.line(to: CGPoint(x: 512, y: y - 154))
      layer.close()
      layer.lineWidth = 38
      layer.lineJoinStyle = .round
      NSColor(srgbRed: 0.1, green: 0.68 + CGFloat(i) * 0.13, blue: 0.94, alpha: 1).set()
      if i == 2 { layer.fill() } else { layer.stroke() }
    }
    NSGraphicsContext.restoreGraphicsState()
    let filename = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try image.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent(filename))
  }
}
