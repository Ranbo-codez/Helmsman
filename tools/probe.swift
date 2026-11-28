import Foundation
import CoreGraphics
import ImageIO
// usage: probe file.png x,y[,label] ...   prints mean RGB + HSV of a 15x15 patch (full-image coords)
let a = CommandLine.arguments
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!
let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
let w = img.width, h = img.height
var buf = [UInt8](repeating: 0, count: w*h*4)
let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
for p in a.dropFirst(2) {
  let f = p.split(separator: ",")
  let x = Int(f[0])!, y = Int(f[1])!; let lab = f.count > 2 ? String(f[2]) : ""
  var r = 0.0, g = 0.0, b = 0.0, n = 0.0
  for yy in max(0,y-7)...min(h-1,y+7) { for xx in max(0,x-7)...min(w-1,x+7) { let i = (yy*w+xx)*4; r += Double(buf[i]); g += Double(buf[i+1]); b += Double(buf[i+2]); n += 1 } }
  r /= n; g /= n; b /= n
  let mx = max(r,g,b), mn = min(r,g,b); var hue = 0.0
  if mx > mn { if mx == r { hue = 60*((g-b)/(mx-mn)).truncatingRemainder(dividingBy: 6) } else if mx == g { hue = 60*((b-r)/(mx-mn)+2) } else { hue = 60*((r-g)/(mx-mn)+4) } }
  if hue < 0 { hue += 360 }
  let s = mx > 0 ? (mx-mn)/mx : 0
  print(String(format: "%-10@ (%4d,%4d) RGB %3.0f %3.0f %3.0f  H %3.0f S %.2f V %3.0f", lab as NSString, x, y, r, g, b, hue, s, mx))
}
