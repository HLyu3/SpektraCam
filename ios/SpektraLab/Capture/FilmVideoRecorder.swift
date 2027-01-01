//  FilmVideoRecorder.swift — 视频模式 (实验性功能): the camera's live frames and the microphone's sound into a file. Three ways
//  (`VideoSettings.Take`): the camera's own picture as it comes; the film's colours at once, through the roll's cube and the
//  viewfinder's exposure (no grain or halation); or the original in Apple Log with the exposures the viewfinder showed, to be
//  developed afterwards (`ClipDeveloper`).
//  The frames are the video data output's, at the lens format `CameraController.applyVideo` chose.

import AVFoundation
import CoreImage
import Photos
import VideoToolbox

final class FilmVideoRecorder: @unchecked Sendable {
    struct Recorded: Sendable { let url: URL; let seconds: Double; let exposures: [FilmClip.Exposure] }

    private let lock = NSLock()
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var started = false
    /// The first frame's pixel format.
    private var kind: OSType = 0
    private var look: ((CIImage) -> CIImage)?
    private var exposure: (() -> Float)?
    private var exposures: [FilmClip.Exposure] = []
    private var from = CMTime.zero, last = CMTime.zero
    private var settings = VideoSettings()
    private var turn: CGFloat = 0
    private let context = CIContext(options: [.cacheIntermediates: false])

    var isRecording: Bool { lock.withLock { writer != nil } }

    /// Ready for frames; the file starts at the first one. `look` turns a camera frame into the film's (`.live`); `exposure`
    /// is what the film viewfinder shows now (`.later`). `turn`: degrees clockwise the picture is turned for playback (the
    /// phone held on its side).
    func start(to url: URL, settings: VideoSettings, turn: CGFloat, look: ((CIImage) -> CIImage)?, exposure: (() -> Float)?) {
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
        writer.movieFragmentInterval = CMTime(value: 10, timescale: 1)       // an app that is killed loses ten seconds, not all
        lock.withLock {
            self.writer = writer; self.look = look; self.exposure = exposure; started = false
            self.settings = settings; self.turn = turn
            exposures = []
            videoInput = nil; audioInput = nil; adaptor = nil
        }
    }

    /// From the camera's video queue.
    func append(video sample: CMSampleBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let writer, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        if videoInput == nil {
            guard isRight(pixels) else { return }      // a frame from before the camera changed over
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings(pixels),
                                           sourceFormatHint: look == nil ? CMSampleBufferGetFormatDescription(sample) : nil)
            input.expectsMediaDataInRealTime = true
            input.transform = CGAffineTransform(rotationAngle: turn * .pi / 180)
            guard writer.canAdd(input) else { return }
            writer.add(input)
            videoInput = input
            kind = CVPixelBufferGetPixelFormatType(pixels)
            if look != nil {
                adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: CVPixelBufferGetWidth(pixels), kCVPixelBufferHeightKey as String: CVPixelBufferGetHeight(pixels),
                ])
            }
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48_000, AVEncoderBitRateKey: 128_000,
            ])
            audio.expectsMediaDataInRealTime = true
            if writer.canAdd(audio) { writer.add(audio); audioInput = audio }
        }
        guard CVPixelBufferGetPixelFormatType(pixels) == kind else { return }      // the camera is changing over already
        if !started {
            guard writer.startWriting() else {
                NSLog("SpektraLab video: %@", "\(String(describing: writer.error))")
                self.writer = nil      // a second `startWriting` on a failed writer raises
                return
            }
            writer.startSession(atSourceTime: time)
            started = true
            from = time
        }
        if let exposure { FilmClip.note(Double(exposure()), at: (time - from).seconds, in: &exposures) }
        guard let input = videoInput, input.isReadyForMoreMediaData else { return }
        guard let look else {
            if input.append(sample) { last = time }
            return
        }
        guard let adaptor, let pool = adaptor.pixelBufferPool else { return }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return }
        // Tagged as what it is, and drawn into that: untagged, players guessed and showed it lighter than the viewfinder had.
        let tags = ClipPixels.tags(p3: settings.printSpace == .p3)
        for (key, value) in tags { CVBufferSetAttachment(out, key, value, .shouldPropagate) }
        let space = CVImageBufferCreateColorSpaceFromAttachments(Dictionary(uniqueKeysWithValues: tags) as CFDictionary)?.takeRetainedValue()
        let frame = CIImage(cvPixelBuffer: pixels)
        context.render(look(frame), to: out, bounds: frame.extent, colorSpace: space ?? CGColorSpace(name: CGColorSpace.sRGB)!)
        if adaptor.append(out, withPresentationTime: time) { last = time }
    }

    /// Whether the frame is in the colour space asked for: the camera takes a moment to change over.
    private func isRight(_ pixels: CVPixelBuffer) -> Bool {
        settings.captured.isLog == (CVBufferCopyAttachment(pixels, kCVImageBufferLogTransferFunctionKey, nil) != nil)
    }

    private func outputSettings(_ pixels: CVPixelBuffer) -> [String: Any] {
        let (codec, space) = settings.file
        var s: [String: Any] = [AVVideoCodecKey: codec.type, AVVideoWidthKey: CVPixelBufferGetWidth(pixels), AVVideoHeightKey: CVPixelBufferGetHeight(pixels)]
        if look != nil { s[AVVideoColorPropertiesKey] = ClipPixels.properties(p3: space == .p3) }       // else the frames' own tags
        if !codec.isProRes {                            // ProRes has no rate to set: a key it does not know raises
            var how: [String: Any] = [AVVideoAverageBitRateKey: settings.bitRate, AVVideoExpectedSourceFrameRateKey: settings.fps]
            if space.isLog {                            // read again piece by piece: a frame to start on every second, all in order
                how[AVVideoMaxKeyFrameIntervalDurationKey] = 1
                how[AVVideoAllowFrameReorderingKey] = false
            }
            if space.tenBit { how[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
            s[AVVideoCompressionPropertiesKey] = how
        }
        return s
    }

    /// From the microphone's queue.
    func append(audio sample: CMSampleBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard started, let input = audioInput, input.isReadyForMoreMediaData else { return }
        input.append(sample)
    }

    /// Ends the file. Nil when nothing was recorded.
    func finish() async -> Recorded? {
        let (writer, began, seconds, exposures) = lock.withLock { () -> (AVAssetWriter?, Bool, Double, [FilmClip.Exposure]) in
            defer { self.writer = nil; videoInput = nil; audioInput = nil; adaptor = nil; started = false; look = nil; exposure = nil }
            return (self.writer, started, (last - from).seconds + 1 / Double(max(settings.fps, 1)), self.exposures)
        }
        guard let writer, began else { return nil }
        await writer.finishWriting()
        if writer.status != .completed {
            // The phone is full, say: the file is good up to its last ten seconds.
            NSLog("SpektraLab video: %@", "\(String(describing: writer.error))")
            guard let kept = try? await AVURLAsset(url: writer.outputURL).load(.duration).seconds, kept > 0 else {
                try? FileManager.default.removeItem(at: writer.outputURL)
                return nil
            }
            return Recorded(url: writer.outputURL, seconds: kept, exposures: exposures)
        }
        return Recorded(url: writer.outputURL, seconds: seconds, exposures: exposures)
    }

    /// Kept out of any actor: Photos runs the change block on its own queue (a change block written in main-actor code inherits that isolation and traps).
    nonisolated static func saveToPhotos(_ url: URL, taken: Date? = nil) async -> Bool {
        #if DEBUG
        if DebugHooks.scratchLibrary != nil { DebugHooks.keep(url); return true }
        #endif
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: url, options: nil)
                if let taken { request.creationDate = taken }
            }
            return true
        } catch {
            NSLog("SpektraLab video save: %@", "\(error)")
            return false
        }
    }
}
