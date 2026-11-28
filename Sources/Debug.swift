import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Loads an image file into RGBA bytes (used by --analyze on screenshots).
final class LoadedImage {
    let width: Int, height: Int
    var data: [UInt8]
    init?(path: String) {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        width = img.width; height = img.height
        data = [UInt8](repeating: 0, count: width * height * 4)
        let ok = data.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        if !ok { return nil }
    }
    func withRaw<T>(_ body: (RawFrame) -> T) -> T {
        data.withUnsafeBufferPointer { body(RawFrame(ptr: $0.baseAddress!, width: width, height: height, bytesPerRow: width * 4, bgra: false)) }
    }
}

enum DebugDraw {
    /// Draws what the pilot sees: red = obstacle, dark = ignored (HUD/boat), yellow = horizon, cyan = chosen heading.
    static func overlay(_ a: Analysis, scale: Int = 3, label: String = "") -> CGImage? {
        let w = a.small.w, h = a.small.h
        let W = w * scale, H = h * scale + 40
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // flip so y goes down
        ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                var r = CGFloat(a.small.r[i]) / 255, g = CGFloat(a.small.g[i]) / 255, b = CGFloat(a.small.b[i]) / 255
                if !a.valid[i] { r *= 0.35; g *= 0.35; b *= 0.35 }
                if a.obstacle[i] { r = 1; g = 0.1; b = 0.1 }
                ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
                ctx.fill(CGRect(x: x * scale, y: y * scale, width: scale, height: scale))
            }
        }
        let s = CGFloat(scale)
        // horizon
        ctx.setStrokeColor(CGColor(red: 1, green: 0.9, blue: 0, alpha: 1)); ctx.setLineWidth(2)
        ctx.move(to: CGPoint(x: 0, y: a.geo.horizon * Double(s))); ctx.addLine(to: CGPoint(x: Double(W), y: a.geo.horizon * Double(s))); ctx.strokePath()
        // boat box
        ctx.setStrokeColor(a.geo.boatFound ? CGColor(red: 0.2, green: 1, blue: 0.3, alpha: 1) : CGColor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1))
        ctx.stroke(CGRect(x: CGFloat(a.geo.boatX0) * s, y: CGFloat(a.geo.boatY0) * s, width: CGFloat(a.geo.boatX1 - a.geo.boatX0 + 1) * s, height: CGFloat(a.geo.boatY1 - a.geo.boatY0 + 1) * s))
        // headings: grey = straight, cyan = chosen
        let p = a.plan
        if !p.candidates.isEmpty {
            let o = CGPoint(x: a.geo.originX * Double(s), y: a.geo.originY * Double(s))
            ctx.setLineWidth(2)
            ctx.setStrokeColor(CGColor(red: 0.7, green: 0.7, blue: 0.7, alpha: 0.8))
            ctx.move(to: o); ctx.addLine(to: CGPoint(x: p.candidates[p.straight] * Double(s), y: a.geo.horizon * Double(s))); ctx.strokePath()
            ctx.setStrokeColor(CGColor(red: 0, green: 1, blue: 1, alpha: 1)); ctx.setLineWidth(3)
            ctx.move(to: o); ctx.addLine(to: CGPoint(x: p.candidates[p.best] * Double(s), y: a.geo.horizon * Double(s))); ctx.strokePath()
            // cost strip along the bottom: candidate positions mapped across the width
            let n = p.costs.count
            for k in 0..<n {
                let c = min(1, p.costs[k] * 2.5)
                ctx.setFillColor(CGColor(red: c, green: 1 - c, blue: 0.1, alpha: 1))
                let x0 = CGFloat(k) * CGFloat(W) / CGFloat(n)
                ctx.fill(CGRect(x: x0, y: CGFloat(h) * s + 4, width: CGFloat(W) / CGFloat(n) - 1, height: 14))
            }
            let bx = (CGFloat(p.best) + 0.5) * CGFloat(W) / CGFloat(n)
            ctx.setFillColor(CGColor(red: 0, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: bx - 3, y: CGFloat(h) * s + 20, width: 6, height: 16))
        }
        return ctx.makeImage()
    }

    /// Scaled-down copy of a captured frame (for run logs).
    static func cgImage(raw: RawFrame, width: Int) -> CGImage? {
        let mutable = UnsafeMutableRawPointer(mutating: raw.ptr)
        let info: UInt32 = raw.bgra ? (CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let src = CGContext(data: mutable, width: raw.width, height: raw.height, bitsPerComponent: 8, bytesPerRow: raw.bytesPerRow,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info), let full = src.makeImage() else { return nil }
        let h = Int(Double(raw.height) * Double(width) / Double(raw.width))
        guard let dst = CGContext(data: nil, width: width, height: h, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        dst.interpolationQuality = .medium
        dst.draw(full, in: CGRect(x: 0, y: 0, width: width, height: h))
        return dst.makeImage()
    }

    static func write(_ img: CGImage, to path: String, jpeg: Bool = false) {
        let url = URL(fileURLWithPath: path)
        let type = (jpeg ? UTType.jpeg : UTType.png).identifier as CFString
        guard let dst = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else { return }
        let opts: [CFString: Any] = jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.6] : [:]
        CGImageDestinationAddImage(dst, img, opts as CFDictionary)
        CGImageDestinationFinalize(dst)
    }

    static func summary(_ a: Analysis) -> String {
        let p = a.plan
        return String(format: "boat=%@ ship=%.3f inBoat=%@ danger=%d votes=%@ chat=%@(%.4f) horizon=%.0f/%d steer=%+.2f threat=%.2f@%.2f near=%.3f top=%d",
                      a.geo.boatFound ? "y" : "n", a.shipOrange, a.inBoat ? "y" : "n", a.danger, a.dangerVotes.description,
                      a.chat ? "y" : "n", a.chatDensity, a.geo.horizon, a.small.h, p.steer, p.threat, p.threatDistance, p.nearThreat, a.topRows)
    }
}
