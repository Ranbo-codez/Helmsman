import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
// sheet out.png cellWidth cols img...
let a = CommandLine.arguments
let out = a[1], cw = Int(a[2])!, cols = Int(a[3])!
let paths = Array(a.dropFirst(4))
var imgs: [CGImage] = []
for p in paths { if let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) { imgs.append(i) } }
let ch = Int(Double(cw) * Double(imgs[0].height) / Double(imgs[0].width))
let rows = (imgs.count + cols - 1) / cols
let W = cols * cw, H = rows * (ch + 14)
let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
for (k, im) in imgs.enumerated() {
  let c = k % cols, r = k / cols
  ctx.draw(im, in: CGRect(x: c*cw, y: H - (r+1)*(ch+14), width: cw, height: ch))
}
let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dst, ctx.makeImage()!, nil); CGImageDestinationFinalize(dst)
