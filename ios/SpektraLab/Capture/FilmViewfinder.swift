//  FilmViewfinder.swift — the camera's live frames through the roll's colour cube, on the GPU.
//  Colour and tone of the film on its paper; no grain or halation (those are developed after).

import CoreImage
import MetalKit
import SwiftUI

/// Holds the newest frame and the cube; the video queue writes, the display link reads.
final class FilmViewfinderRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    /// One for the app's life: its Core Image context and the cube's GPU program are made once, not on every visit
    /// to the camera (that, with the black view below, was the pause on opening it).
    static let shared = FilmViewfinderRenderer()

    private let lock = NSLock()
    private var frame: CIImage?
    private var cube: CIFilter?
    let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private lazy var context: CIContext? = device.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }

    /// Whether the newest frame from the camera is wider than tall (kept while frozen: the framing turn waits on it).
    private(set) var newestIsLandscape = false
    /// The front camera's framing turn, as Camera does it: the last picture held and blurred while the sensor
    /// switches, then the live picture back as the blur clears (a black dip read as a flash).
    private var frozen = false
    private var clearsAt: CFTimeInterval = 0
    private static let blurSigma = 22.0, clearing = 0.3

    func beginTurn() { lock.lock(); frozen = true; sharpHold = false; lock.unlock() }
    func endTurn() { lock.lock(); frozen = false; clearsAt = CACurrentMediaTime() + Self.clearing; lock.unlock() }
    /// A lens change: the last picture held SHARP while the session swaps cameras (it stalls a few frames), then live.
    private var sharpHold = false
    func hold() { lock.lock(); if !frozen { frozen = true; sharpHold = true }; lock.unlock() }
    func release() { lock.lock(); if sharpHold { frozen = false; sharpHold = false }; lock.unlock() }

    func push(_ pixels: CVPixelBuffer) {
        // A log frame keeps its codes: the system would read them as ordinary video.
        let log = pixels.isLog
        let image = log ? CIImage(cvPixelBuffer: pixels, options: [.colorSpace: NSNull()]) : CIImage(cvPixelBuffer: pixels)
        lock.lock()
        newestIsLandscape = image.extent.width > image.extent.height
        if !frozen { frame = image; frameIsLog = log }
        lock.unlock()
    }

    /// Whether the frame, and the colours the cube was made for, are a log curve's.
    private var frameIsLog = false, cubeIsLog = false

    /// A log frame exposed by a factor on the light it stands for.
    private static let logExposure: CIColorKernel? = {
        let source = """
        #include <CoreImage/CoreImage.h>
        using namespace metal;
        static float light(float p) {
            const float r0 = -0.05641088f, rt = 0.01f, c = 47.28711236f;
            if (p >= c * (rt - r0) * (rt - r0)) return exp2((p - 0.69336945f) / 0.08550479f) - 0.00964052f;
            return p > 0.0f ? sqrt(p / c) + r0 : r0;
        }
        static float code(float r) {
            const float r0 = -0.05641088f, c = 47.28711236f;
            if (r >= 0.01f) return 0.08550479f * log2(r + 0.00964052f) + 0.69336945f;
            return r > r0 ? c * (r - r0) * (r - r0) : 0.0f;
        }
        extern "C" float4 spkLogExposure(coreimage::sample_t s, float gain) {
            return float4(code(light(s.r) * gain), code(light(s.g) * gain), code(light(s.b) * gain), 1.0f);
        }
        """
        return (try? CIKernel.kernels(withMetalString: source))?.first as? CIColorKernel
    }()

    /// `image` exposed by `ev` and through the cube `filter`.
    static func onFilm(_ image: CIImage, ev: Float, log: Bool, cube filter: CIFilter) -> CIImage? {
        let moved = abs(ev) > 0.02
        guard log else {
            filter.setValue(moved ? image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev]) : image, forKey: kCIInputImageKey)
            return filter.outputImage
        }
        filter.setValue(moved ? logExposure?.apply(extent: image.extent, arguments: [image, exp2(ev)]) ?? image : image, forKey: kCIInputImageKey)
        return filter.outputImage?.matchedToWorkingSpace(from: CGColorSpace(name: CGColorSpace.sRGB)!)      // the cube's own answers
    }

    static func filter(_ data: Data, size: Int, log: Bool) -> CIFilter? {
        // For log codes the plain cube: its colours in are numbers, not a colour space's.
        guard let f = CIFilter(name: log ? "CIColorCube" : "CIColorCubeWithColorSpace") else { return nil }
        f.setValue(size, forKey: "inputCubeDimension")
        f.setValue(data, forKey: "inputCubeData")
        if !log { f.setValue(CGColorSpace(name: CGColorSpace.sRGB), forKey: "inputColorSpace") }
        return f
    }

    /// `log`: made for the codes of a log curve (`ViewModel.viewfinderLUT`).
    func setCube(_ data: Data?, size: Int, log: Bool = false) {
        let filter = data.flatMap { Self.filter($0, size: size, log: log) }
        lock.lock(); cube = filter; cubeIsLog = log; cubeData = data.map { ($0, size) }; lock.unlock()
    }

    private var cubeData: (Data, Int)?

    /// What a recorded frame goes through (`FilmVideoRecorder`): the roll's cube and the viewfinder's exposure, as the
    /// film view draws them. Its own filter: it runs on the video queue while `draw` runs on the main one. nil = no film.
    func recordingLook() -> ((CIImage) -> CIImage)? {
        guard !plain, let (data, size) = lock.withLock({ cubeIsLog ? nil : cubeData }), let f = Self.filter(data, size: size, log: false) else { return nil }
        nonisolated(unsafe) let filter = f
        return { [weak self] image in Self.onFilm(image, ev: self?.exposureShown ?? 0, log: false, cube: filter) ?? image }
    }

    /// The exposure the film view is drawn with now.
    var exposureShown: Float { lock.withLock { shownEV } }

    /// The meter the roll's develop uses (`PhotoRecipe.exposureMethod`) and the exposure dragged in the viewfinder:
    /// the film view is exposed as the shot will be developed, not as the camera exposed the video
    /// (a white wall came out a stop darker than the viewfinder showed it, 2026-12-03).
    private var meterMethod = "balanced", bias: Float = 0, targetEV: Float = 0, shownEV: Float = 0

#if DEBUG
    var debugFrame: CIImage? { lock.withLock { frame } }
#endif

    func setMeter(method: String, bias: Float) {
        lock.lock(); meterMethod = method; self.bias = bias; lock.unlock()
    }

    /// From the camera's video queue, about five times a second.
    func meter(_ levels: [Int]) {
        lock.lock(); let method = meterMethod, bias = bias; lock.unlock()
        // Apple's exposure already holds the dragged bias; the develop meters it away, then adds it back.
        let ev = ViewfinderCalibration.meterEV(counts: levels, method: method).map { $0 + bias } ?? 0
        lock.lock(); targetEV = min(max(ev, -4), 4); lock.unlock()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// Draw the frames as they are, no film (the front camera's 实景: the system preview layer drew its square
    /// sensor squashed; these frames are right).
    var plain = false
    /// 视频: the whole 16:9 frame inside the box (black bars), as the preview layer's resizeAspect.
    var fit = false

    /// 一卷's rangefinder: the middle of the picture (`size`, a share of the view) drawn a second time `beside` itself, half
    /// through; the two meet where the lens is in focus. Written and read on the main thread.
    var double: (beside: CGVector, size: CGSize)?

    func draw(in view: MTKView) {
        // A frame the cube was not made for (the camera is changing over to a log curve or back): the last picture stands.
        lock.lock(); let image = plain || cube == nil || frameIsLog == cubeIsLog ? frame : nil, log = frameIsLog; let cube = plain ? nil : cube; let frozen = frozen && !sharpHold; let clearsAt = clearsAt
        shownEV += (targetEV - shownEV) * 0.12          // eased: the meter moves smoothly, as a camera's does
        let ev = shownEV
        lock.unlock()
        let left = clearsAt - CACurrentMediaTime()
        let sigma = frozen ? Self.blurSigma : left > 0 ? Self.blurSigma * left / Self.clearing : 0
        guard let image, plain || cube != nil, let context, let queue,
              let drawable = view.currentDrawable, let commands = queue.makeCommandBuffer() else { return }
        // Fill the view (as the preview layer's resizeAspectFill does), then the film's colours.
        let target = CGSize(width: view.drawableSize.width, height: view.drawableSize.height)
        let k = (fit ? min : max)(target.width / image.extent.width, target.height / image.extent.height)
        var scaled = image.transformed(by: CGAffineTransform(scaleX: k, y: k))
        scaled = scaled.transformed(by: CGAffineTransform(translationX: (target.width - scaled.extent.width) / 2 - scaled.extent.minX,
                                                          y: (target.height - scaled.extent.height) / 2 - scaled.extent.minY))
        guard var out = cube.map({ Self.onFilm(scaled, ev: ev, log: log, cube: $0) }) ?? scaled else { return }
        if fit { out = out.composited(over: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: target))) }
        if let double {
            let w = target.width * double.size.width, h = target.height * double.size.height
            let patch = CGRect(x: ((target.width - w) / 2).rounded(), y: ((target.height - h) / 2).rounded(), width: w.rounded(), height: h.rounded())
            // Core Image counts up from the foot.
            let second = out.transformed(by: CGAffineTransform(translationX: target.width * double.beside.dx, y: -target.height * double.beside.dy))
            let both = second.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: out, kCIInputTimeKey: 0.5])
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1.12, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1.08, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0.84, w: 0)])
            out = both.cropped(to: patch).composited(over: out)
        }
        if sigma > 0.5 {
            out = out.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: CGRect(origin: .zero, size: target))
        }
        context.render(out, to: drawable.texture, commandBuffer: commands,
                       bounds: CGRect(origin: .zero, size: target), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        commands.present(drawable)
        commands.commit()
    }
}

struct FilmViewfinder: UIViewRepresentable {
    let renderer: FilmViewfinderRenderer
    /// Off screen (the camera page kept a moment after it is left) it must not draw: an unseen Metal layer never
    /// gives its drawables back, and every draw then waited on the main thread for one — the app froze for seconds.
    var active = true
    /// Black, not see-through, until it draws: on the front camera the system preview under it is squashed and
    /// showed through as a second, ghost picture while the framing turned.
    var opaque = false

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.device)
        view.framebufferOnly = false          // Core Image writes into the drawable's texture
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.delegate = renderer
        view.isUserInteractionEnabled = false
        // See-through until it has drawn: the live preview under it shows (plain colours) instead of black while the
        // film's cube is made.
        view.isOpaque = false
        view.backgroundColor = .clear
        view.layer.isOpaque = false
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        view.isPaused = !active
        view.isOpaque = opaque
        view.backgroundColor = opaque ? .black : .clear
        view.layer.isOpaque = opaque
    }
}

extension CVPixelBuffer {
    /// A camera's frame in a log curve. It says so from iOS 17.2 on; before, no log is offered (`VideoSettings.Space.capture`).
    var isLog: Bool {
        if #available(iOS 17.2, *) { CVBufferCopyAttachment(self, kCVImageBufferLogTransferFunctionKey, nil) != nil } else { false }
    }
}
