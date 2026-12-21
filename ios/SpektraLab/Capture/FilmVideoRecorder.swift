//  FilmVideoRecorder.swift — 视频模式 (实验性功能): the camera's live frames through the roll's colour cube and the
//  viewfinder's exposure (what the film viewfinder shows), written as HEVC / H.264 with the microphone's sound and saved
//  to Photos. Colour and tone of the film only — no grain or halation; a full develop per frame is offline work.
//  The frames are the video data output's, at the lens format `CameraController.applyVideo` chose (4K / 1080p, 24–60 fps).
//  shortcut: no grain or halation; grain could come from a tiled noise texture.

import AVFoundation
import CoreImage
import Photos

final class FilmVideoRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var started = false
    private var look: ((CIImage) -> CIImage)?
    private var url: URL?
    private var settings = VideoSettings()
    private var turn: CGFloat = 0
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    var isRecording: Bool { lock.withLock { writer != nil } }

    /// Ready for frames; the file starts at the first one. `look` turns a camera frame into the film's (nil = as is).
    /// `turn`: degrees clockwise the picture is turned for playback (the phone held on its side).
    func start(look: ((CIImage) -> CIImage)?, settings: VideoSettings, turn: CGFloat) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SpektraCam_\(UUID().uuidString).mov")
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
        lock.withLock {
            self.writer = writer; self.url = url; self.look = look; started = false
            self.settings = settings; self.turn = turn
            videoInput = nil; audioInput = nil; adaptor = nil
        }
    }

    /// From the camera's video queue.
    func append(video sample: CMSampleBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let writer, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        if videoInput == nil {
            let w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: settings.codec.type, AVVideoWidthKey: w, AVVideoHeightKey: h,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: settings.bitRate,
                                                  AVVideoExpectedSourceFrameRateKey: settings.fps],
            ])
            input.expectsMediaDataInRealTime = true
            input.transform = CGAffineTransform(rotationAngle: turn * .pi / 180)
            guard writer.canAdd(input) else { return }
            writer.add(input)
            videoInput = input
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            ])
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48_000, AVEncoderBitRateKey: 128_000,
            ])
            audio.expectsMediaDataInRealTime = true
            if writer.canAdd(audio) { writer.add(audio); audioInput = audio }
        }
        if !started {
            guard writer.startWriting() else { NSLog("SpektraLab video: %@", "\(String(describing: writer.error))"); return }
            writer.startSession(atSourceTime: time)
            started = true
        }
        guard let input = videoInput, input.isReadyForMoreMediaData, let adaptor, let pool = adaptor.pixelBufferPool else { return }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return }
        let frame = CIImage(cvPixelBuffer: pixels)
        context.render(look?(frame) ?? frame, to: out, bounds: frame.extent, colorSpace: space)
        adaptor.append(out, withPresentationTime: time)
    }

    /// From the microphone's queue.
    func append(audio sample: CMSampleBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard started, let input = audioInput, input.isReadyForMoreMediaData else { return }
        input.append(sample)
    }

    /// Ends the file and saves it to Photos. Returns false when nothing was recorded or saving failed.
    func finish() async -> Bool {
        let (writer, url, began) = lock.withLock { () -> (AVAssetWriter?, URL?, Bool) in
            defer { self.writer = nil; videoInput = nil; audioInput = nil; adaptor = nil; started = false }
            return (self.writer, self.url, started)
        }
        guard let writer, let url, began else { return false }
        await writer.finishWriting()
        guard writer.status == .completed else { NSLog("SpektraLab video: %@", "\(String(describing: writer.error))"); return false }
        defer { try? FileManager.default.removeItem(at: url) }
        return await Self.saveToPhotos(url)
    }

    /// Kept out of any actor: Photos runs the change block on its own queue (a change block written in main-actor code inherits that isolation and traps).
    nonisolated private static func saveToPhotos(_ url: URL) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            }
            return true
        } catch {
            NSLog("SpektraLab video save: %@", "\(error)")
            return false
        }
    }
}
