//  ClipCheck.swift — _CLIP=<picture in tmp/> (DEBUG, scratch library only): films the picture as the camera would in Apple Log,
//  panning over it with a tone in the background, develops the clip with one pause on the way, and measures the print: its
//  colours against a photo developed from the same light and against the viewfinder's, its frames, times, sound and tags.
//  _SHOOT_CLIP: a real recording on a phone (`film`).
//  _CLIP_AS=4k,30,hevc,709,log,120 (size, rate, print's codec and space, original's space, frames).

#if DEBUG
import AVFoundation
import CoreImage
import os
import UIKit

/// A picture as the camera's 10-bit Apple Log frames.
private final class LogFilm: @unchecked Sendable {
    let width: Int, height: Int, fps: Int, wide: Bool
    /// The light itself, linear ProPhoto: what a photo of it would be developed from.
    let scene: [Float]
    private var luma: [UInt16], chroma: [UInt16]

    init(_ frame: DecodedFrame, width: Int, height: Int, fps: Int, wide: Bool) {
        (self.width, self.height, self.fps, self.wide) = (width, height, fps, wide)
        let w = width, h = height
        var light = [Float](repeating: 0, count: w * h * 3), codes = [SIMD3<Float>](repeating: .zero, count: w * h)
        let back = AppleLog.toProPhoto(wide: wide).inverse
        let scale = min(Float(frame.width) / Float(w), Float(frame.height) / Float(h))
        let left = (Float(frame.width) - Float(w) * scale) / 2, top = (Float(frame.height) - Float(h) * scale) / 2
        frame.pixels.withUnsafeBufferPointer { px in
            for y in 0..<h {
                let fy = min(max(top + (Float(y) + 0.5) * scale - 0.5, 0), Float(frame.height - 1)), y0 = Int(fy), y1 = min(y0 + 1, frame.height - 1), v = fy - Float(y0)
                for x in 0..<w {
                    let fx = min(max(left + (Float(x) + 0.5) * scale - 0.5, 0), Float(frame.width - 1)), x0 = Int(fx), x1 = min(x0 + 1, frame.width - 1), u = fx - Float(x0)
                    func at(_ x: Int, _ y: Int) -> SIMD3<Float> { let i = (y * frame.width + x) * 3; return SIMD3(px[i], px[i + 1], px[i + 2]) }
                    let c = (at(x0, y0) * (1 - u) + at(x1, y0) * u) * (1 - v) + (at(x0, y1) * (1 - u) + at(x1, y1) * u) * v
                    let i = y * w + x, l = back * c
                    light[i * 3] = c.x; light[i * 3 + 1] = c.y; light[i * 3 + 2] = c.z
                    codes[i] = SIMD3(AppleLog.code(l.x), AppleLog.code(l.y), AppleLog.code(l.z))
                }
            }
        }
        scene = light
        func y(_ c: SIMD3<Float>) -> Float { c.x * 0.2627 + c.y * 0.6780 + c.z * 0.0593 }
        func code(_ v: Float) -> UInt16 { UInt16(min(max(v.rounded(), 0), 1023)) << 6 }
        luma = codes.map { code(64 + 876 * y($0)) }
        chroma = [UInt16](repeating: 0, count: w * h / 2)
        for cy in 0..<h / 2 { for cx in 0..<w / 2 {
            var sum = SIMD3<Float>.zero
            for j in 0..<2 { for (dx, k) in [(-1, Float(0.125)), (0, 0.25), (1, 0.125)] { sum += codes[(cy * 2 + j) * w + min(max(cx * 2 + dx, 0), w - 1)] * k } }
            let l = y(sum)
            chroma[(cy * w / 2 + cx) * 2] = code(512 + 896 * (sum.z - l) / 1.8814)
            chroma[(cy * w / 2 + cx) * 2 + 1] = code(512 + 896 * (sum.x - l) / 1.4746)
        } }
    }

    /// Pixels the picture has moved to the left in frame `i`.
    func shift(_ i: Int) -> Int { i * 2 % width }

    func pixels(_ i: Int) -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &out)
        let b = out!, d = shift(i)
        CVPixelBufferLockBaseAddress(b, [])
        for (plane, src, rows) in [(0, luma, height), (1, chroma, height / 2)] {
            let base = CVPixelBufferGetBaseAddressOfPlane(b, plane)!, row = CVPixelBufferGetBytesPerRowOfPlane(b, plane)
            src.withUnsafeBufferPointer { s in
                for y in 0..<rows {
                    let to = (base + y * row).assumingMemoryBound(to: UInt16.self), from = s.baseAddress! + y * width
                    to.update(from: from + d, count: width - d); (to + width - d).update(from: from, count: d)
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        for (k, v) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020), (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020),
                       (kCVImageBufferLogTransferFunctionKey, kCVImageBufferLogTransferFunction_AppleLog)] { CVBufferSetAttachment(b, k, v, .shouldPropagate) }
        return b
    }

    func sample(_ i: Int) -> CMSampleBuffer {
        let b = pixels(i)
        var format: CMVideoFormatDescription?, out: CMSampleBuffer?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: b, formatDescriptionOut: &format)
        var t = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(fps)), presentationTimeStamp: CMTime(value: CMTimeValue(3600 * fps + i), timescale: CMTimeScale(fps)), decodeTimeStamp: .invalid)
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: b, formatDescription: format!, sampleTiming: &t, sampleBufferOut: &out)
        return out!
    }

    /// The tone while frame `i` is shown: 440 Hz.
    func sound(_ i: Int) -> CMSampleBuffer {
        let n = 48_000 / fps
        var kind = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                               mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, out: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &kind, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 2, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: n * 2, flags: 0, blockBufferOut: &block)
        let wave = (0..<n).map { Int16(6000 * sin(Double(i * n + $0) / 48_000 * 440 * 2 * .pi)) }
        CMBlockBufferReplaceDataBytes(with: wave, blockBuffer: block!, offsetIntoDestination: 0, dataLength: n * 2)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: n,
                                                             presentationTimeStamp: CMTime(value: CMTimeValue(3600 * 48_000 + i * n), timescale: 48_000), packetDescriptions: nil, sampleBufferOut: &out)
        return out!
    }
}

extension DebugHooks {
    /// The means of a picture's cells, in Display P3, 0…255: grain gone, colour left.
    private static func cells(_ image: CGImage) -> [Double] {
        let w = 48, h = 27, by = 8
        var px = [UInt8](repeating: 0, count: w * by * h * by * 4)
        px.withUnsafeMutableBytes { b in
            let c = CGContext(data: b.baseAddress, width: w * by, height: h * by, bitsPerComponent: 8, bytesPerRow: w * by * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: w * by, height: h * by))
        }
        var out = [Double](repeating: 0, count: w * h * 3)
        for y in 0..<h * by { for x in 0..<w * by { for k in 0..<3 { out[((y / by) * w + x / by) * 3 + k] += Double(px[(y * w * by + x) * 4 + k]) / Double(by * by) } } }
        return out
    }

    private static func compare(_ name: String, _ a: CGImage, _ b: CGImage) {
        let x = cells(a), y = cells(b), d = zip(x, y).map { $0 - $1 }
        let mean = (0..<3).map { k in stride(from: k, to: d.count, by: 3).reduce(0) { $0 + d[$1] } / Double(d.count / 3) }
        NSLog("SpektraLab CLIP %@: mean difference %.2f, largest %.1f of 255; r %+.2f g %+.2f b %+.2f", name, d.reduce(0) { $0 + abs($1) } / Double(d.count), d.map(abs).max() ?? 0, mean[0], mean[1], mean[2])
    }

    private static func keep(_ image: CGImage, _ name: String) {
        try? UIImage(cgImage: image).pngData()?.write(to: .temporaryDirectory.appending(path: "clip-\(name).png"))
    }

    @MainActor static func clip(_ model: ViewModel) async {
        guard let picture = ProcessInfo.processInfo.environment["SPEKTRAFILM_UI_TEST_CLIP"], scratchLibrary != nil, let engine = model.engine else { return }
        let how = (ProcessInfo.processInfo.environment["SPEKTRAFILM_UI_TEST_CLIP_AS"] ?? "").split(separator: ",").map(String.init)
        func part(_ i: Int, _ other: String) -> String { how.indices.contains(i) ? how[i] : other }
        var v = VideoSettings()
        v.film = true
        v.size = VideoSettings.Size(rawValue: part(0, "1080")) ?? .hd; v.fps = Int(part(1, "30")) ?? 30
        v.codec = VideoSettings.Codec(rawValue: part(2, "hevc")) ?? .hevc; v.space = VideoSettings.Space(rawValue: part(3, "709")) ?? .rec709
        v.negativeSpace = VideoSettings.Space(rawValue: part(4, "log")) ?? .log
        let count = Int(part(5, "120")) ?? 120, settings = v, wide = v.negativeSpace == .log2
        let (w, h) = (Int(v.size.dimensions.width), Int(v.size.dimensions.height))
        while model.catalog.films.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
        guard let data = try? Data(contentsOf: .temporaryDirectory.appending(path: picture)), let look = model.rollRecipe("kodak_portra_400"),
              let film = await Task.detached(operation: { (try? ImageDecoder.decode(data: data, maxLongEdge: w)).map { LogFilm($0, width: w, height: h, fps: settings.fps, wide: wide) } }).value else { NSLog("SpektraLab CLIP: no picture"); return }

        // Filmed, the exposure moving by a stop on the way.
        let recorder = FilmVideoRecorder()
        nonisolated(unsafe) var ev: Float = -0.5
        guard let made = model.newClip(look, v, turn: 90, ev: Double(ev)) else { return }
        recorder.start(to: made.url, settings: v, turn: 90, look: nil) { ev }
        for i in 0..<count {
            ev = -0.5 + Float(i) / Float(count)
            recorder.append(audio: film.sound(i)); recorder.append(video: film.sample(i))
            try? await Task.sleep(for: .milliseconds(w > 1920 ? 250 : 70))
        }
        let got = await recorder.finish()
        model.endClip(made.id, got)
        guard got != nil, let c = model.capture.clips.first(where: { $0.id == made.id }) else { NSLog("SpektraLab CLIP: nothing recorded"); return }
        NSLog("SpektraLab CLIP recorded %.2f s, %d exposures, %lld bytes", c.seconds, c.exposures.count, (try? FileManager.default.attributesOfItem(atPath: made.url.path)[.size] as? Int64) ?? 0)

        // Developed, with a pause after a piece and a half.
        let t0 = Date()
        model.developClips([c.id])
        if count > 100 {
            while (model.capture.clipProgress?.done ?? 0) < 75, model.capture.clipTask != nil { try? await Task.sleep(for: .milliseconds(20)) }
            model.pauseClip(c.id)
            while model.capture.clipTask != nil { try? await Task.sleep(for: .milliseconds(20)) }
            NSLog("SpektraLab CLIP paused after %.1f s; begun %@, printed %@", Date().timeIntervalSince(t0), "\(model.begun(c))", "\(String(describing: model.capture.clips.first?.printed))")
            model.developClips([c.id])
        }
        while model.capture.clipTask != nil { try? await Task.sleep(for: .milliseconds(50)) }
        let after = model.capture.clips.first { $0.id == c.id }
        NSLog("SpektraLab CLIP developed %d frames of %dx%d in %.1f s, printed %@, problem %@", count, w, h, Date().timeIntervalSince(t0), "\(after?.printed != nil)", after?.problem ?? "none")

        guard let shown = await measure(fps: v.fps, middle: count / 2) else { return }
        let mid = count / 2
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!, context = CIContext(options: [.cacheIntermediates: false])
        let seen = CIImage(cvPixelBuffer: shown)
        guard let printed = context.createCGImage(seen, from: seen.extent, format: .RGBA16, colorSpace: p3, deferred: false) else { return }
        keep(printed, "print")
        // The same light as a photo: no log, no video in between.
        let shift = film.shift(mid)
        guard let buffer = engine.device.makeBuffer(length: w * h * 12, options: .storageModeShared) else { return }
        let to = buffer.contents().assumingMemoryBound(to: Float.self)
        film.scene.withUnsafeBufferPointer { s in
            for y in 0..<h { for x in 0..<w { for k in 0..<3 { to[(y * w + x) * 3 + k] = max(s[(y * w + (x + shift) % w) * 3 + k], 0) } } }
        }
        let t = Double(mid) / Double(v.fps)
        if let photo = try? await engine.developFrame(buffer, width: w, height: h, params: c.delta(at: t, filmName: model.filmName(for: look.filmStock), aspect: Double(w) / Double(h))),
           let image = try? Layer2Renderer.image(of: photo, space: Layer2Renderer.previewSpace) {
            keep(image, "photo")
            compare("print against a photo", printed, image)
        }
        // The viewfinder's picture of that frame.
        if let cube = await model.viewfinderLUT(roll: "kodak_portra_400", log: v.negativeSpace), let f = FilmViewfinderRenderer.filter(cube, size: ViewModel.viewfinderLUTSize, log: true),
           let view = FilmViewfinderRenderer.onFilm(CIImage(cvPixelBuffer: film.pixels(mid), options: [.colorSpace: NSNull()]), ev: Float(c.ev(at: t)), log: true, cube: f),
           let image = context.createCGImage(view, from: view.extent, format: .RGBA16, colorSpace: p3, deferred: false) {
            keep(image, "finder")
            compare("print against the viewfinder", printed, image)
        }
        NSLog("SpektraLab CLIP done, exposure there %+.2f", c.ev(at: t))
    }

    /// The print's frames, times, sound and tags in the log; its frame in the middle.
    private static func measure(fps: Int, middle: Int) async -> CVPixelBuffer? {
        let print = AVURLAsset(url: .temporaryDirectory.appending(path: "clip-print.mov"))
        guard let track = try? await print.loadTracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: print) else { NSLog("SpektraLab CLIP: no print"); return nil }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
        reader.add(out); reader.startReading()
        var frames = 0, gaps = 0, before = CMTime.invalid, shown: CVPixelBuffer?
        while let s = out.copyNextSampleBuffer() {
            guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(s)
            if before.isValid, abs((t - before).seconds - 1 / Double(fps)) > 0.002 { gaps += 1 }
            if frames == middle { shown = b }
            before = t; frames += 1
        }
        let sound = try? await print.loadTracks(withMediaType: .audio).first?.load(.timeRange), whole = try? await print.load(.duration), turned = try? await track.load(.preferredTransform)
        NSLog("SpektraLab CLIP print: %d frames, %d gaps, last at %.3f s, %.3f s long, sound %.3f + %.3f s, transform %@, day %@", frames, gaps, before.seconds, whole?.seconds ?? 0,
              sound?.start.seconds ?? -1, sound?.duration.seconds ?? 0, "\(turned.map { [$0.a, $0.b, $0.c, $0.d] } ?? [])", "\(String(describing: try? await print.load(.creationDate)?.load(.stringValue)))")
        guard let shown else { return nil }
        NSLog("SpektraLab CLIP tags: %@", "\((CVBufferCopyAttachments(shown, .shouldPropagate) as? [String: Any] ?? [:]).filter { $0.key.contains("Color") || $0.key.contains("Transfer") || $0.key.contains("Matrix") })")
        return shown
    }

    /// _VIDEO_MODES=1, on a phone: into every kind of 视频, from one to the next and back to photos, on every lens, with the
    /// frames that come (=lenses: only the lenses, ~20 s). Nothing is recorded. A pixel format the lens lacks raises, and only a real camera does.
    @MainActor static func videoModes() async {
        guard let what = ProcessInfo.processInfo.environment["SPEKTRAFILM_UI_TEST_VIDEO_MODES"] else { return }
        let camera = CameraController.shared, seen = OSAllocatedUnfairLock(initialState: "no frame"), before = camera.onVideoSample
        camera.onVideoSample = { sample in
            before?(sample)
            guard let p = CMSampleBufferGetImageBuffer(sample) else { return }
            let log = CVBufferCopyAttachment(p, kCVImageBufferLogTransferFunctionKey, nil) as? String ?? "-"
            let transfer = CVBufferCopyAttachment(p, kCVImageBufferTransferFunctionKey, nil) as? String ?? "-"
            let words = "\(CameraController.four(CVPixelBufferGetPixelFormatType(p))) \(CVPixelBufferGetWidth(p))x\(CVPixelBufferGetHeight(p)) log \(log) transfer \(transfer)"
            seen.withLock { $0 = words }
        }
        defer { camera.onVideoSample = before }
        func look(_ name: String) async {
            seen.withLock { $0 = "no frame" }
            try? await Task.sleep(for: .milliseconds(700))
            NSLog("SpektraLab MODES %@: %@", name, seen.withLock { $0 })
        }
        func set(_ change: (inout VideoSettings) -> Void) -> VideoSettings { var v = VideoSettings(); change(&v); return v }
        let kinds: [(String, VideoSettings)] = [
            ("later log hevc", set { $0.film = true }),
            ("later log prores", set { $0.film = true; $0.negativeCodec = .prores }),
            ("later log2 1080p60", set { $0.film = true; $0.negativeSpace = .log2; $0.size = .hd; $0.fps = 60 }),
            ("live hevc", set { $0.film = true; $0.later = false }),
            ("live prores p3", set { $0.film = true; $0.later = false; $0.codec = .prores; $0.space = .p3 }),
            ("plain 709", set { _ in }),
            ("plain h264 p3", set { $0.codec = .h264; $0.space = .p3 }),
            ("plain hlg", set { $0.space = .hlg }),
            ("plain prores 709", set { $0.codec = .prores }),
            ("plain prores log2", set { $0.codec = .prores; $0.space = .log2 }),
        ]
        UIApplication.shared.isIdleTimerDisabled = true
        try? await Task.sleep(for: .seconds(2))
        await look("photo at first")
        if what != "lenses" {
            for (name, v) in kinds { camera.setVideo(v); await look(name) }              // from one to the next
            camera.setVideo(nil); await look("photo")
            for (name, v) in kinds { camera.setVideo(v); await look(name); camera.setVideo(nil); await look("photo after " + name) }
        }
        let lenses = camera.lenses.map(\.device) + [camera.frontLens?.device].compactMap { $0 }
        for k in [0, 4, 7, 9] {                                                    // another lens under way, and back to photos on it
            camera.setVideo(kinds[k].1)
            for d in lenses { camera.use(d); await look("\(kinds[k].0) on \(d.localizedName)") }
            camera.setVideo(nil); await look("photo on \(lenses.last?.localizedName ?? "-")")
            if let main = camera.lenses.first(where: { $0.device.deviceType == .builtInWideAngleCamera }) { camera.use(main.device) }
            await look("photo on the main lens")
        }
        NSLog("SpektraLab MODES at the end: %@", camera.debugVideo)
        NSLog("SpektraLab MODES done")
    }

    /// _SHOOT_CLIP=<seconds>, on a phone: the camera page really records so long in 视频 with the settings given at launch, then
    /// develops it; speed, memory and heat in the log. Nothing goes to Photos. The print and its middle frame stay in tmp/
    /// until _SHOOT_CLIP=0, the original is removed at once.
    @MainActor static func film(_ model: ViewModel, video: (Bool) -> Void, start: () -> Void, stop: () -> Void, close: () -> Void) async {
        guard let seconds = ProcessInfo.processInfo.environment["SPEKTRAFILM_UI_TEST_SHOOT_CLIP"].flatMap(Double.init), let scratch = scratchLibrary else { return }
        let tmp = URL.temporaryDirectory, aside = [scratch, URL(filePath: scratch.path + "-video", directoryHint: .isDirectory)]
        for name in ["clip-print.mov", "clip-print.png"] { try? FileManager.default.removeItem(at: tmp.appending(path: name)) }
        defer { for url in aside { try? FileManager.default.removeItem(at: url) } }
        guard seconds > 0 else { NSLog("SpektraLab CLIP done, removed"); return }
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        UIApplication.shared.isIdleTimerDisabled = true
        await pause(3)
        NSLog("SpektraLab CLIP before: %@", CameraController.shared.debugVideo)
        video(true); await pause(3)
        NSLog("SpektraLab CLIP camera: %@", CameraController.shared.debugVideo)
        start(); await pause(seconds); stop(); await pause(3)
        video(false); await pause(2)
        NSLog("SpektraLab CLIP after: %@", CameraController.shared.debugVideo)
        close(); await pause(2)
        guard let c = model.capture.clips.first else { NSLog("SpektraLab CLIP: no original"); _ = await measure(fps: 30, middle: 0); NSLog("SpektraLab CLIP done"); return }
        NSLog("SpektraLab CLIP recorded %.2f s, %d exposures %.2f…%.2f, %lld bytes, turn %.0f, heat %d", c.seconds, c.exposures.count, c.exposures.map(\.ev).min() ?? 0, c.exposures.map(\.ev).max() ?? 0,
              (try? FileManager.default.attributesOfItem(atPath: model.originalURL(c).path)[.size] as? Int64) ?? 0, c.turn, ProcessInfo.processInfo.thermalState.rawValue)
        let t0 = Date(), free = os_proc_available_memory() >> 20, watch = MemoryLowWater()
        model.developClips([c.id])
        while model.capture.clipTask != nil { await pause(0.1) }
        NSLog("SpektraLab CLIP developed in %.1f s, free %d MB, lowest %d, heat %d, problem %@", Date().timeIntervalSince(t0), free, watch.stop(), ProcessInfo.processInfo.thermalState.rawValue,
              model.capture.clips.first?.problem ?? "none")
        if let shown = await measure(fps: c.fps, middle: Int(c.seconds * Double(c.fps) / 2)) {
            let seen = CIImage(cvPixelBuffer: shown)
            if let image = CIContext().createCGImage(seen, from: seen.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, deferred: false) { keep(image, "print") }
        }
        NSLog("SpektraLab CLIP done")
    }
}
#endif
