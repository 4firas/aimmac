// Render the Aimmy chevron into the macOS app icon at each native resolution.
import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = scale * points
        let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: CGFloat(pixels)/1024, y: CGFloat(pixels)/1024)
        let bezel = CGPath(roundedRect: CGRect(x: 90, y: 90, width: 844, height: 844),
                           cornerWidth: 196, cornerHeight: 196, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -16), blur: 32, color: NSColor.black.withAlphaComponent(0.32).cgColor)
        c.addPath(bezel)
        c.fillPath()
        c.restoreGState()
        c.addPath(bezel)
        c.clip()
        let colors = [NSColor(srgbRed: 0.66, green: 0.44, blue: 1, alpha: 1).cgColor,
                      NSColor(srgbRed: 0.44, green: 0.17, blue: 0.83, alpha: 1).cgColor,
                      NSColor(srgbRed: 0.16, green: 0.04, blue: 0.38, alpha: 1).cgColor]
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.55, 1])!
        c.drawLinearGradient(gradient, start: CGPoint(x: 400, y: 940), end: CGPoint(x: 624, y: 84),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.addPath(bezel)
        c.setLineWidth(12)
        c.setStrokeColor(NSColor.white.withAlphaComponent(0.46).cgColor)
        c.strokePath()
        c.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: NSColor.black.withAlphaComponent(0.22).cgColor)
        c.setStrokeColor(NSColor.white.cgColor)
        c.setLineWidth(100)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.move(to: CGPoint(x: 258, y: 391))
        c.addLine(to: CGPoint(x: 512, y: 645))
        c.addLine(to: CGPoint(x: 766, y: 391))
        c.strokePath()
        let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
        let file = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(file))
    }
}
