import Foundation
import CoreGraphics
import Vision

/// Reads the area-name banner / boss name at the top centre of the screen.
enum BannerReader {
    /// Crops the banner area out of a full-resolution frame.
    static func crop(_ raw: RawFrame, top: Int) -> CGImage? {
        let gh = raw.height - top
        let rc = Layout.banner
        let x0 = Int(rc.x0 * Double(raw.width)), x1 = Int(rc.x1 * Double(raw.width))
        let y0 = top + Int(rc.y0 * Double(gh)), y1 = top + Int(rc.y1 * Double(gh))
        let w = x1 - x0, h = y1 - y0
        guard w > 10, h > 10 else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let src = raw.ptr + (y0 + y) * raw.bytesPerRow + x0 * 4
            for x in 0..<w {
                let s = src + x * 4, d = (y * w + x) * 4
                if raw.bgra { buf[d] = s[2]; buf[d + 1] = s[1]; buf[d + 2] = s[0] } else { buf[d] = s[0]; buf[d + 1] = s[1]; buf[d + 2] = s[2] }
                buf[d + 3] = 255
            }
        }
        return buf.withUnsafeMutableBytes { p -> CGImage? in
            guard let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
    }

    /// Returns all text lines found (synchronous; ~30-80 ms on Apple silicon).
    static func read(_ img: CGImage) -> [String] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.minimumTextHeight = 0.08
        let handler = VNImageRequestHandler(cgImage: img, options: [:])
        do { try handler.perform([req]) } catch { return [] }
        // the real banner is centred; chat lines poke in from the left, so only accept centred text
        return (req.results ?? []).compactMap { obs -> String? in
            let cx = obs.boundingBox.midX
            guard abs(cx - 0.5) < 0.16 else { return nil }
            return obs.topCandidates(1).first?.string
        }
    }

    /// Reads name tags anywhere on the game picture (fast mode), skipping the HUD and chat. ~1280-px frame.
    static func readWorld(_ raw: RawFrame) -> [String] {
        guard let img = DebugDraw.cgImage(raw: raw, width: min(1280, raw.width)) else { return [] }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .fast
        req.usesLanguageCorrection = false
        req.minimumTextHeight = 0.012
        do { try VNImageRequestHandler(cgImage: img, options: [:]).perform([req]) } catch { return [] }
        let skip = Layout.hud + [Layout.chat]
        return (req.results ?? []).compactMap { obs -> String? in
            let b = obs.boundingBox                  // Vision: origin bottom-left
            let cx = Double(b.midX), cy = 1 - Double(b.midY)
            if skip.contains(where: { cx >= $0.x0 && cx <= $0.x1 && cy >= $0.y0 && cy <= $0.y1 }) { return nil }
            return obs.topCandidates(1).first?.string
        }
    }

    /// The first recognition loads the text model (can take ~25 s). Do it once at launch.
    static func warmUp() {
        let ctx = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 256,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        if let img = ctx.makeImage() { _ = read(img) }
    }

    /// True if `needle` appears in `hay` with at most ~1 wrong letter per 6.
    static func fuzzyContains(_ hay: String, _ needle: String) -> Bool {
        if hay.contains(needle) { return true }
        let h = Array(hay), n = Array(needle)
        let maxErr = max(1, n.count / 6)
        guard h.count >= n.count - maxErr else { return false }
        // approximate substring match (Sellers' algorithm)
        var prev = [Int](repeating: 0, count: h.count + 1)
        for i in 1...n.count {
            var cur = [Int](repeating: i, count: h.count + 1)
            for j in 1...max(1, h.count) where j <= h.count {
                let cost = n[i - 1] == h[j - 1] ? 0 : 1
                cur[j] = min(prev[j - 1] + cost, prev[j] + 1, cur[j - 1] + 1)
            }
            prev = cur
        }
        return (prev.min() ?? 99) <= maxErr
    }
}
