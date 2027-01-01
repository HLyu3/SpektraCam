//  CanvasRenderer.swift — draws the developed picture in the editor: aspect-fit, zoomed and panned, and with Enable
//  HDR lifted past white on a screen that can show it.
//
//  The texture arrives already encoded in Display P3 (the preview session's output), and the view's layer is tagged
//  extended Display P3, so the picture is drawn as it is — no colour transform here.

import Foundation
import Metal
import MetalKit
import MetalPerformanceShaders

@MainActor
final class CanvasRenderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let log2YPipeline: MTLComputePipelineState

    private(set) var texture: MTLTexture?
    private var isOriginal = false
    private var fit = PictureFit(picture: .zero, view: CGSize(width: 2, height: 3))

    /// Asks the view for a picture (set by `MetalCanvas`): it draws only when told.
    var redraw: (() -> Void)?
    /// The view that shows it.
    weak var view: UIView?

    // MARK: the zoom's detail

    /// A part of the picture from the full-size photo, laid over it: where it is (0…1), and the texture it is a part of —
    /// over any other (a newer develop, the original held up) it is not drawn.
    struct Detail {
        let texture: MTLTexture
        let rect: CGRect
        let of: ObjectIdentifier
    }
    private(set) var detail: Detail?
    private var look: CanvasLook?
    /// Told what is in view whenever that changes (`ViewModel.lookedAt`).
    var looked: ((CanvasLook) -> Void)?

    func setDetail(_ detail: Detail?) {
        guard detail != nil || self.detail != nil else { return }
        self.detail = detail
        redraw?()
    }

    // MARK: Enable HDR

    /// The session's curve while the photo's HDR is on; nil draws the SDR picture.
    private(set) var hdr: HDRGrainGain.Tables?
    /// The local tone L (log2 Y under a Gaussian) of the current texture, made when either changes.
    private var localTone: MTLTexture?
    private var localToneOf: MTLTexture?
    /// A slide's gain (log2, r32Float, the preview's size) and its top: drawn instead of the curve while set.
    private var slideGain: MTLTexture?
    private var slideTop = 1.0
    /// σ of the local tone, px: upstream's floor (a grain a pixel wide, `HDRGrainGain.sigmaRange`).
    private static let sigma: Float = 2

    /// The canvas's shaders (`Canvas.metal`) come from the app's own metallib, never the engine's: the engine checks
    /// its kernels were built with safe math, and the app's are built by Xcode with its own settings.
    init?(device: MTLDevice) {
        guard let queue = device.makeCommandQueue(),
              // `makeDefaultLibrary(bundle:)` throws (an Objective-C exception if called without `try`).
              let library = try? device.makeDefaultLibrary(bundle: .main),
              let vertex = library.makeFunction(name: "canvasVertex"),
              let fragment = library.makeFunction(name: "canvasFragment"),
              let log2Y = library.makeFunction(name: "canvasLog2Y"),
              let log2YPipeline = try? device.makeComputePipelineState(function: log2Y)
        else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = MetalCanvas.pixelFormat
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.log2YPipeline = log2YPipeline
    }

    /// `original`: the imported photograph held up, as the camera wrote it: no HDR of the film's over it.
    func setTexture(_ texture: MTLTexture?, original: Bool = false) {
        self.texture = texture
        isOriginal = original
    }

    /// `pan` in view points.
    func setViewport(zoom: CGFloat, pan: CGSize) {
        fit.zoom = zoom
        fit.pan = pan
    }

    /// Back in the app: a frame made as it was left, or its local tone, may have been refused by the system.
    func drawAgain() {
        localToneOf = nil
        redraw?()
    }

    func setSlideGain(_ texture: MTLTexture?, top: Double) {
        slideGain = texture
        slideTop = top
        redraw?()
    }

    /// Turns HDR on with the session's tables, or off with nil.
    func setHDR(_ tables: HDRGrainGain.Tables?) {
        guard tables != hdr else { return }
        hdr = tables
        if tables == nil { localTone = nil; localToneOf = nil }
        redraw?()
    }

    private func makeLocalTone(for source: MTLTexture) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: source.width,
                                                         height: source.height, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        guard let commands = queue.makeCommandBuffer(),
              let raw = device.makeTexture(descriptor: d), let blurred = device.makeTexture(descriptor: d),
              let encoder = commands.makeComputeCommandEncoder() else { return }
        encoder.setComputePipelineState(log2YPipeline)
        encoder.setTexture(source, index: 0)
        encoder.setTexture(raw, index: 1)
        encoder.cover(source.width, source.height, by: log2YPipeline)
        encoder.endEncoding()
        MPSImageGaussianBlur(device: device, sigma: Self.sigma)
            .encode(commandBuffer: commands, sourceTexture: raw, destinationTexture: blurred)
        commands.commit()        // ahead of the frame's own buffer, which reads it
        localTone = blurred
        localToneOf = source
    }

    func draw(in view: MTKView) {
        guard let texture, let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if view.bounds.width > 0, view.bounds.height > 0 { fit.view = view.bounds.size }
        fit.picture = CGSize(width: texture.width, height: texture.height)
        let place = fit.rect
        // Left, right, bottom, top in normalised device coordinates (−1…1 each way).
        var rect = SIMD4(Float(place.minX / fit.view.width * 2 - 1), Float(place.maxX / fit.view.width * 2 - 1),
                         Float(1 - place.maxY / fit.view.height * 2), Float(1 - place.minY / fit.view.height * 2))
        let now = CanvasLook(part: fit.visible, pixels: place.width * view.drawableSize.width / fit.view.width, of: ObjectIdentifier(texture))
        if now != look { look = now; looked?(now) }
        // HDR: x = lo, hi, top, κ, ρmax, τ, the screen's share of the headroom, mode (0 off, 1 curve, 2 slide).
        var hdrParams = SIMD8<Float>(repeating: 0)
        var tables = [Float](repeating: 0, count: 512)
        let screen = log2(max(Double(view.window?.screen.potentialEDRHeadroom ?? 1), 1))
        if isOriginal {
            encoder.setFragmentTexture(texture, index: 1)
        } else if let slideGain {
            let top = log2(max(slideTop, 1.0001))
            hdrParams = SIMD8(0, 0, Float(top), 0, 0, 0, Float(min(1, screen / top)), 2)
            encoder.setFragmentTexture(slideGain, index: 1)
        } else if let hdr {
            if localToneOf !== texture { makeLocalTone(for: texture) }
            hdrParams = SIMD8(Float(hdr.lo), Float(hdr.hi), Float(hdr.top), Float(hdr.kappa), Float(hdr.rhoMax),
                              Float(hdr.tau), Float(min(1, screen / max(hdr.top, 1e-6))), localTone == nil ? 0 : 1)
            encoder.setFragmentTexture(localTone ?? texture, index: 1)
            for (i, v) in hdr.ks.prefix(256).enumerated() { tables[i] = v }
            for (i, v) in hdr.slope.prefix(256).enumerated() { tables[256 + i] = v }
        } else {
            encoder.setFragmentTexture(texture, index: 1)
        }
        // The detail's left, top, right, bottom on the picture, and how many of its pixels a screen's covers each way.
        var part = SIMD4<Float>(repeating: 0), taps: UInt32 = 1
        if let detail, detail.of == ObjectIdentifier(texture) {
            part = SIMD4(Float(detail.rect.minX), Float(detail.rect.minY), Float(detail.rect.maxX), Float(detail.rect.maxY))
            taps = UInt32(min(max((CGFloat(detail.texture.width) / detail.rect.width / now.pixels / 2).rounded(.up), 1), 4))
            encoder.setFragmentTexture(detail.texture, index: 2)
        } else {
            encoder.setFragmentTexture(texture, index: 2)
        }
        encoder.setFragmentBytes(&part, length: MemoryLayout<SIMD4<Float>>.size, index: 3)
        encoder.setFragmentBytes(&taps, length: MemoryLayout<UInt32>.size, index: 4)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentBytes(&rect, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
        encoder.setFragmentBytes(&hdrParams, length: MemoryLayout<SIMD8<Float>>.size, index: 1)
        tables.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)   // one triangle covers the view
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }
}
