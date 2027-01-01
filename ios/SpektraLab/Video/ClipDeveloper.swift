//  ClipDeveloper.swift — 拍完再冲: a video's original, frame by frame through the engine and 后期, into a print of the same length.
//  The print is made in pieces of 60 frames, each a file of its own, then put together with the original's sound, nothing
//  encoded twice: iOS takes the GPU and the encoder from an app that is left, and only the piece under way is made again.

import AVFoundation
import Metal
import VideoToolbox

final class ClipDeveloper: @unchecked Sendable {
    struct Failure: LocalizedError { let what: String; init(_ what: String) { self.what = what }; var errorDescription: String? { what } }

    let clip: FilmClip
    /// Shown frames' times, in order; a piece starts and ends on one of them, so the pieces meet without a gap.
    let times: [CMTime]
    let duration: CMTime
    let width: Int, height: Int
    private let engine: SpektraEngine, pixels: ClipPixels
    private let asset: AVURLAsset, track: AVAssetTrack
    /// Where the pieces lie.
    private let folder: URL
    private let filmName: String
    private let input: MTLBuffer
    /// The original is ProRes: 4:2:2.
    private let fullColour: Bool

    init(clip: FilmClip, original: URL, folder: URL, filmName: String, engine: SpektraEngine) async throws {
        (self.clip, self.folder, self.filmName, self.engine) = (clip, folder, filmName, engine)
        asset = AVURLAsset(url: original)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure(String(localized: "原片打不开")) }
        self.track = track
        let size = try await track.load(.naturalSize), whole = try await track.load(.timeRange)
        let kind = try await track.load(.formatDescriptions).first.map(CMFormatDescriptionGetMediaSubType) ?? 0
        fullColour = ![kCMVideoCodecType_HEVC, kCMVideoCodecType_H264].contains(kind)
        (width, height, duration) = (Int(size.width), Int(size.height), whole.end)
        var times: [CMTime] = []
        if let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() {
            repeat { times.append(cursor.presentationTimeStamp) } while cursor.stepInDecodeOrder(byCount: 1) == 1
        }
        self.times = times.filter { $0.isNumeric && $0 >= .zero }.sorted()
        guard !self.times.isEmpty else { throw Failure(String(localized: "原片里没有画面")) }
        pixels = try ClipPixels(device: engine.device)
        guard let input = engine.device.makeBuffer(length: width * height * 12, options: .storageModeShared) else { throw Failure(String(localized: "内存不够")) }
        self.input = input
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    var pieces: Int { FilmClip.pieces(frames: times.count) }
    private func url(_ piece: Int) -> URL { folder.appending(path: "\(piece).mov") }
    func isMade(_ piece: Int) -> Bool { FileManager.default.fileExists(atPath: url(piece).path) }

    /// One frame's print, whole (`FilmClip.delta`, then the look's 后期).
    private func develop(_ frame: CVPixelBuffer, at t: Double) async throws -> Layer2Source {
        try GPUWork.run { try pixels.scene(frame, wide: clip.negative == VideoSettings.Space.log2.rawValue, into: input) }
        let print = try await engine.developFrame(input, width: width, height: height,
                                                  params: clip.delta(at: t, filmName: filmName, aspect: Double(width) / Double(height)))
        guard let a = clip.look.adjustments, a.isActive, let layer2 = Layer2Renderer.shared else { return print }
        let out = try layer2.makeBuffer(width: print.width, height: print.height)
        try GPUWork.run { try layer2.apply(print, a, into: out) }
        return Layer2Source(buffer: out, width: print.width, height: print.height)
    }

    private func reader(from a: CMTime, to b: CMTime) throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
        let reader = try AVAssetReader(asset: asset)
        let format = fullColour ? kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        reader.timeRange = CMTimeRange(start: a, end: b)
        guard reader.startReading() else { throw reader.error ?? Failure(String(localized: "原片读不出来")) }
        return (reader, output)
    }

    /// Makes one piece. `next` is asked before every frame: it may wait (a photo is being edited), and throws to stop.
    func make(_ piece: Int, next: @MainActor @Sendable () async throws -> Void, done: @MainActor @Sendable (Int) -> Void) async throws {
        let first = piece * FilmClip.piece, last = min(first + FilmClip.piece, times.count)
        let start = times[first], end = last < times.count ? times[last] : max(duration, times[last - 1] + CMTime(value: 1, timescale: CMTimeScale(clip.fps)))
        let (reader, output) = try reader(from: start, to: end)
        defer { if reader.status == .reading { reader.cancelReading() } }

        let half = folder.appending(path: "making.mov")
        try? FileManager.default.removeItem(at: half)
        let writer = try AVAssetWriter(outputURL: half, fileType: .mov)
        let codec = VideoSettings.Codec(rawValue: clip.codec) ?? .hevc, p3 = clip.space == VideoSettings.Space.p3.rawValue
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings(codec, p3: p3))
        input.expectsMediaDataInRealTime = false
        input.transform = CGAffineTransform(rotationAngle: clip.turn * .pi / 180)
        let format = codec.isProRes ? kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
            : codec == .h264 ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard writer.canAdd(input) else { throw Failure(String(localized: "这台手机不能写 \(codec.title)")) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure(String(localized: "写不了成片")) }
        var finished = false
        defer { if !finished { writer.cancelWriting(); try? FileManager.default.removeItem(at: half) } }
        writer.startSession(atSourceTime: start)

        var made = 0
        while let sample = output.copyNextSampleBuffer() {
            let t = CMSampleBufferGetPresentationTimeStamp(sample)
            guard t >= start, t < end, let frame = CMSampleBufferGetImageBuffer(sample) else { continue }
            try await next()
            let print = try await develop(frame, at: t.seconds)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Failure(String(localized: "写不了成片")) }
                try await Task.sleep(for: .milliseconds(4))
            }
            var out: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) }
            guard let out else { throw writer.error ?? Failure(String(localized: "内存不够")) }
            try GPUWork.run { try pixels.write(print, to: out, p3: p3) }
            guard adaptor.append(out, withPresentationTime: t) else { throw writer.error ?? Failure(String(localized: "写不了成片")) }
            made += 1
            await done(first + made)
        }
        guard reader.status == .completed else { throw reader.error ?? Failure(String(localized: "原片读不出来")) }
        guard made == last - first else { throw Failure(String(localized: "原片少了 \(last - first - made) 帧")) }
        input.markAsFinished()
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure(String(localized: "写不了成片")) }
        finished = true
        try FileManager.default.moveItem(at: half, to: url(piece))
    }

    private func settings(_ codec: VideoSettings.Codec, p3: Bool) -> [String: Any] {
        var s: [String: Any] = [AVVideoCodecKey: codec.type, AVVideoWidthKey: width, AVVideoHeightKey: height,
                                AVVideoColorPropertiesKey: ClipPixels.properties(p3: p3)]
        if !codec.isProRes {
            let rate = VideoSettings.bitRate(codec, size: width * height > 1920 * 1080 ? .uhd : .hd, fps: clip.fps, dense: true)
            var how: [String: Any] = [AVVideoAverageBitRateKey: rate, AVVideoExpectedSourceFrameRateKey: clip.fps,
                                      AVVideoAllowFrameReorderingKey: false]          // the pieces are joined as they are
            if codec == .hevc { how[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
            s[AVVideoCompressionPropertiesKey] = how
        }
        return s
    }

    /// All pieces one after another with the original's sound, as `out`.
    func join(to out: URL) async throws {
        let whole = AVMutableComposition()
        guard let picture = whole.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure(String(localized: "写不了成片")) }
        var at = CMTime.zero
        for k in 0..<pieces {
            let part = AVURLAsset(url: url(k), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let t = try await part.loadTracks(withMediaType: .video).first else { throw Failure(String(localized: "成片少了一段")) }
            let range = try await t.load(.timeRange)
            try picture.insertTimeRange(range, of: t, at: at)
            at = at + range.duration
        }
        picture.preferredTransform = CGAffineTransform(rotationAngle: clip.turn * .pi / 180)
        // From the first frame on: that is where the print's time starts.
        if let sound = try await asset.loadTracks(withMediaType: .audio).first,
           let track = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let has = try await sound.load(.timeRange).intersection(CMTimeRange(start: times[0], duration: at))
            if has.duration > .zero { try track.insertTimeRange(has, of: sound, at: has.start - times[0]) }
        }
        guard let export = AVAssetExportSession(asset: whole, presetName: AVAssetExportPresetPassthrough) else { throw Failure(String(localized: "写不了成片")) }
        let day = AVMutableMetadataItem()
        day.identifier = .quickTimeMetadataCreationDate
        day.value = ISO8601DateFormatter().string(from: clip.taken) as NSString
        export.metadata = [day]
        try? FileManager.default.removeItem(at: out)
        try await export.export(to: out, as: .mov)
    }

    func removePieces() { try? FileManager.default.removeItem(at: folder) }

    /// A still out of the middle, as the print will look.
    func still() async throws -> CGImage {
        let t = times[times.count / 2]
        let (reader, output) = try reader(from: t, to: t + CMTime(value: 1, timescale: 10))
        defer { reader.cancelReading() }
        guard let sample = output.copyNextSampleBuffer(), let frame = CMSampleBufferGetImageBuffer(sample) else { throw reader.error ?? Failure(String(localized: "原片里没有画面")) }
        return try Layer2Renderer.image(of: try await develop(frame, at: CMSampleBufferGetPresentationTimeStamp(sample).seconds), space: Layer2Renderer.previewSpace)
    }
}
