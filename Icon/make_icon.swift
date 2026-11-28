import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
// Draws a ship's wheel over a night sea. usage: make_icon out.png
let S = 1024
let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: S*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let cs = CGColorSpaceCreateDeviceRGB()
let inset: CGFloat = 100, R: CGFloat = 180
let tile = CGPath(roundedRect: CGRect(x: inset, y: inset, width: CGFloat(S) - 2*inset, height: CGFloat(S) - 2*inset), cornerWidth: R, cornerHeight: R, transform: nil)
ctx.saveGState(); ctx.addPath(tile); ctx.clip()
let bg = CGGradient(colorsSpace: cs, colors: [CGColor(red: 0.05, green: 0.16, blue: 0.36, alpha: 1), CGColor(red: 0.02, green: 0.42, blue: 0.70, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: CGFloat(S)), end: CGPoint(x: 0, y: 0), options: [])
// foam lines
ctx.setStrokeColor(CGColor(red: 0.75, green: 0.9, blue: 1, alpha: 0.35)); ctx.setLineWidth(18); ctx.setLineCap(.round)
for (y, a) in [(250.0, 40.0), (190.0, 30.0)] {
  ctx.move(to: CGPoint(x: 120, y: y)); ctx.addCurve(to: CGPoint(x: 904, y: y), control1: CGPoint(x: 380, y: y + a), control2: CGPoint(x: 640, y: y - a)); ctx.strokePath()
}
ctx.restoreGState()
// wheel
let c = CGPoint(x: 512, y: 540)
let gold = CGColor(red: 0.98, green: 0.78, blue: 0.30, alpha: 1), dark = CGColor(red: 0.55, green: 0.36, blue: 0.10, alpha: 1)
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.45))
ctx.setLineCap(.round)
for i in 0..<8 {
  let a = Double(i) * .pi / 4
  let p0 = CGPoint(x: c.x + 60 * cos(a), y: c.y + 60 * sin(a)), p1 = CGPoint(x: c.x + 330 * cos(a), y: c.y + 330 * sin(a))
  ctx.setStrokeColor(gold); ctx.setLineWidth(34); ctx.move(to: p0); ctx.addLine(to: p1); ctx.strokePath()
  ctx.setFillColor(gold); ctx.fillEllipse(in: CGRect(x: p1.x - 34, y: p1.y - 34, width: 68, height: 68))
}
ctx.setStrokeColor(gold); ctx.setLineWidth(46); ctx.strokeEllipse(in: CGRect(x: c.x - 240, y: c.y - 240, width: 480, height: 480))
ctx.setShadow(offset: .zero, blur: 0, color: nil)
ctx.setStrokeColor(dark); ctx.setLineWidth(8); ctx.strokeEllipse(in: CGRect(x: c.x - 240, y: c.y - 240, width: 480, height: 480))
ctx.setFillColor(gold); ctx.fillEllipse(in: CGRect(x: c.x - 95, y: c.y - 95, width: 190, height: 190))
ctx.setFillColor(dark); ctx.fillEllipse(in: CGRect(x: c.x - 38, y: c.y - 38, width: 76, height: 76))
let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dst, ctx.makeImage()!, nil); CGImageDestinationFinalize(dst)
