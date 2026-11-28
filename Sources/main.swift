import Foundation

let args = CommandLine.arguments

if let i = args.firstIndex(of: "--analyze") {
    // --analyze outDir img1 img2 ...   (offline check of the vision on screenshots)
    let outDir = args[i + 1]
    try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    for path in args[(i + 2)...] {
        guard let img = LoadedImage(path: path) else { print("cannot load \(path)"); continue }
        let an = Analyzer()
        let t0 = Date()
        let a = img.withRaw { an.analyze($0, history: false, cropTop: true) }
        let ms = Date().timeIntervalSince(t0) * 1000
        let name = (path as NSString).lastPathComponent
        let t1 = Date()
        let lines = img.withRaw { raw in BannerReader.crop(raw, top: a.topRows).map(BannerReader.read) ?? [] }
        let ocrMs = Date().timeIntervalSince(t1) * 1000
        let ev = SeaEvents.match(lines).map(\.name)
        print(String(format: "%@ %.0fms ", name, ms) + DebugDraw.summary(a) + String(format: " | ocr %.0fms %@ -> %@", ocrMs, lines.description, ev.description))
        if let o = DebugDraw.overlay(a) { DebugDraw.write(o, to: "\(outDir)/\((name as NSString).deletingPathExtension).png") }
    }
    exit(0)
}

if let i = args.firstIndex(of: "--replay") {
    // --replay outDir img...  feeds each image 20x with history (like a still live stream)
    let outDir = args[i + 1]
    try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    for path in args[(i + 2)...] {
        guard let img = LoadedImage(path: path) else { continue }
        let an = Analyzer()
        var a: Analysis!
        for _ in 0..<20 { a = img.withRaw { an.analyze($0, history: true, cropTop: true) } }
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        print(name, DebugDraw.summary(a), String(format: "motion=%.4f yaw=%.2f", a.motionRel, a.yawShift))
        if let o = DebugDraw.overlay(a) { DebugDraw.write(o, to: "\(outDir)/\(name).png") }
    }
    exit(0)
}
runApp()
