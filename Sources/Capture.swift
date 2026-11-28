import Foundation
import ScreenCaptureKit
import CoreMedia
import CoreVideo

/// Records the Roblox window only (not the rest of the screen), about 10 times a second, like a screen recording.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue: DispatchQueue
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onError: ((String) -> Void)?
    private var stream: SCStream?
    private(set) var running = false
    private var starting = false

    init(queue: DispatchQueue) { self.queue = queue }

    func start(width: Int = 1280, fps: Int = 10) {
        if running || starting { return }
        starting = true
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self] content, error in
            guard let self else { return }
            if let error { self.starting = false; self.onError?("Screen Recording isn't allowed yet (\(error.localizedDescription))"); return }
            guard let content else { self.starting = false; return }
            let wins = content.windows.filter {
                $0.owningApplication?.bundleIdentifier == FrontTracker.robloxID && $0.frame.width >= 400 && $0.frame.height >= 300
            }
            guard let win = wins.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
                self.starting = false; self.onError?("Roblox window not found — is Blox Fruits open?"); return
            }
            let filter = SCContentFilter(desktopIndependentWindow: win)
            let cfg = SCStreamConfiguration()
            cfg.width = width
            cfg.height = Int((Double(width) * win.frame.height / win.frame.width).rounded())
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
            cfg.queueDepth = 4
            cfg.showsCursor = false
            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            do { try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue) } catch {
                self.starting = false; self.onError?("Could not attach to the capture: \(error.localizedDescription)"); return
            }
            s.startCapture { err in
                self.starting = false
                if let err { self.onError?("Could not start screen capture: \(err.localizedDescription)"); return }
                self.stream = s
                self.running = true
            }
        }
    }

    func stop() {
        stream?.stopCapture(completionHandler: nil)
        stream = nil
        running = false
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid, let pb = sb.imageBuffer else { return }
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let st = arr.first?[.status] as? Int, st != SCFrameStatus.complete.rawValue { return }
        onFrame?(pb)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        running = false
        self.stream = nil
        onError?("Screen capture stopped: \(error.localizedDescription)")
    }
}
