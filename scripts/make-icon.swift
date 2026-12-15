// Renders AppIcon.icns (a vinyl record on a dark tile). Run: swift scripts/make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    let rgb = CGColorSpaceCreateDeviceRGB()
    func col(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: rgb, components: [r, g, b, a])! }

    // Tile: Apple's grid puts an 824/1024 rounded square in the canvas.
    let tile = CGRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: s * 0.18, cornerHeight: s * 0.18, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: col(0, 0, 0, 0.45))
    c.addPath(tilePath); c.setFillColor(col(0.07, 0.07, 0.09)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(tilePath); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: [col(0.16, 0.12, 0.22), col(0.05, 0.05, 0.07)] as CFArray, locations: [0, 1])!,
                         start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])

    // Record
    let center = CGPoint(x: s * 0.5, y: s * 0.5), r = s * 0.33
    c.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.04, color: col(0, 0, 0, 0.6))
    c.setFillColor(col(0.03, 0.03, 0.04))
    c.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
    c.setShadow(offset: .zero, blur: 0, color: nil)
    for i in 0..<18 {
        let rr = r * (0.97 - CGFloat(i) * 0.034)
        c.setStrokeColor(col(1, 1, 1, i % 4 == 0 ? 0.14 : 0.06)); c.setLineWidth(max(1, s * 0.0025))
        c.strokeEllipse(in: CGRect(x: center.x - rr, y: center.y - rr, width: 2 * rr, height: 2 * rr))
    }
    // Sheen
    c.saveGState()
    c.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: [col(1, 1, 1, 0), col(1, 1, 1, 0.13), col(1, 1, 1, 0)] as CFArray, locations: [0.3, 0.5, 0.7])!,
                         start: CGPoint(x: center.x - r, y: center.y + r), end: CGPoint(x: center.x + r, y: center.y - r), options: [])
    c.restoreGState()
    // Label: rose → violet, the app's highlight colours
    let lr = r * 0.36
    c.saveGState()
    c.addEllipse(in: CGRect(x: center.x - lr, y: center.y - lr, width: 2 * lr, height: 2 * lr)); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: [col(1, 0.45, 0.8), col(0.62, 0.45, 1)] as CFArray, locations: [0, 1])!,
                         start: CGPoint(x: center.x - lr, y: center.y + lr), end: CGPoint(x: center.x + lr, y: center.y - lr), options: [])
    c.restoreGState()
    let hr = s * 0.016
    c.setFillColor(col(0.05, 0.05, 0.06)); c.fillEllipse(in: CGRect(x: center.x - hr, y: center.y - hr, width: 2 * hr, height: 2 * hr))

    // Tonearm from the top-right corner onto the record
    let pivot = CGPoint(x: s * 0.77, y: s * 0.77)
    c.setLineCap(.round)
    c.setStrokeColor(col(0.82, 0.82, 0.86)); c.setLineWidth(s * 0.022)
    c.move(to: pivot); c.addLine(to: CGPoint(x: s * 0.66, y: s * 0.40)); c.addLine(to: CGPoint(x: s * 0.6, y: s * 0.33)); c.strokePath()
    c.setFillColor(col(0.3, 0.3, 0.34))
    c.saveGState(); c.translateBy(x: s * 0.6, y: s * 0.33); c.rotate(by: -0.6)
    c.fill(CGRect(x: -s * 0.025, y: -s * 0.04, width: s * 0.05, height: s * 0.07)); c.restoreGState()
    let pr = s * 0.045
    c.setFillColor(col(0.22, 0.22, 0.25)); c.fillEllipse(in: CGRect(x: pivot.x - pr, y: pivot.y - pr, width: 2 * pr, height: 2 * pr))
    c.setFillColor(col(0.75, 0.75, 0.78)); c.fillEllipse(in: CGRect(x: pivot.x - pr * 0.4, y: pivot.y - pr * 0.4, width: pr * 0.8, height: pr * 0.8))
    c.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    try! render(pt).write(to: set.appendingPathComponent("icon_\(pt)x\(pt).png"))
    try! render(pt * 2).write(to: set.appendingPathComponent("icon_\(pt)x\(pt)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote AppIcon.icns" : "iconutil failed")
