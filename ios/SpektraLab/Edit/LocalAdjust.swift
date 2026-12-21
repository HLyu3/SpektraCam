//  LocalAdjust.swift — 局部调整 on the GPU: each layer's mask, built from its parts, and the blend of its pass.
//
//  Each layer runs the finish pass again with its offsets added to the whole picture's (`Adjustments.adding`) and is
//  blended over it by its mask — `out = whole + (layer − whole)·m`. The mask is worked out per pixel in the blend
//  kernel from the layer's parts (`LocalAdjustment.mask`, joined by the product forms): linear and radial
//  analytically, luminance from the picture the pass ran on, subject / person (Vision) and brush (painted) from a
//  texture each. Nothing is baked at the picture's size, so the preview, thumbnails and full-size export place a mask
//  alike; a painted mask is drawn at ≤ 2048 px and sampled bilinearly (`BrushMasks`).
//  The masks are in the finished picture's own fractions (the engine's print, the crop and turns already in it).
//  Upstream's local layers (Layer2Local, MaskBaker: scene-referred, ~3,000 lines) are not ported; their brush model
//  (dabs a tenth of the radius apart, flow over ~20 dabs, smoothstep hardness) and product forms are.
//  The panel and the handles on the picture are in `LocalPanel.swift`.

import CoreGraphics
import Foundation
import Metal
import Vision

/// The blend of one layer's pass over the whole picture's, through its mask.
final class LocalBlend: @unchecked Sendable {
    static let shared: LocalBlend? = Layer2Renderer.shared.flatMap { try? LocalBlend(device: $0.device) }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pass: MTLComputePipelineState
    private let maskPass: MTLComputePipelineState
    private let masks: SubjectMasks
    private let brushes: BrushMasks

    /// A part as the kernel reads it. kind: 0 linear, 1 radial, 2 a texture (slot), 3 luminance.
    private struct Part {
        var kind: Int32; var combine: Int32; var inverted: Int32; var slot: Int32
        var a: SIMD4<Float>     // linear: x0 y0 x1 y1 · radial: cx cy rx ry · luminance: low high soft
        var b: SIMD4<Float>     // radial: feather
    }
    private struct Head { var size: SIMD2<UInt32>; var sourceSize: SIMD2<UInt32>; var count: Int32; var pad = SIMD3<Int32>() }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Part { int kind; int combine; int inverted; int slot; float4 a; float4 b; };
    struct Head { uint2 size; uint2 sourceSize; int count; int3 pad; };

    static float slotValue(int slot, float2 p, texture2d<float> t0, texture2d<float> t1, texture2d<float> t2,
                           texture2d<float> t3) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        switch (slot) {
            case 0: return t0.sample(s, p, level(0)).r;
            case 1: return t1.sample(s, p, level(0)).r;
            case 2: return t2.sample(s, p, level(0)).r;
            default: return t3.sample(s, p, level(0)).r;
        }
    }

    static float maskAt(float2 p, constant Head& h, constant Part* parts, device const ushort4* src,
                        texture2d<float> t0, texture2d<float> t1, texture2d<float> t2, texture2d<float> t3) {
        float m = 0.0;
        for (int i = 0; i < h.count; i++) {
            Part q = parts[i];
            float c;
            if (q.kind == 0) {
                float2 d = q.a.zw - q.a.xy;
                float t = dot(p - q.a.xy, d) / max(dot(d, d), 1e-6);
                c = 1.0 - smoothstep(0.0, 1.0, t);
            } else if (q.kind == 1) {
                float r = length((p - q.a.xy) / max(q.a.zw, float2(1e-4)));
                float f = clamp(q.b.x, 0.01, 1.0);
                c = 1.0 - smoothstep(1.0 - f, 1.0, r);
            } else if (q.kind == 2) {
                c = slotValue(q.slot, p, t0, t1, t2, t3);
            } else {
                uint2 si = min(uint2(p * float2(h.sourceSize)), h.sourceSize - 1);
                float3 rgb = float3(src[si.y * h.sourceSize.x + si.x].rgb) / 65535.0;
                float y = dot(rgb, float3(0.2126, 0.7152, 0.0722));
                float soft = max(q.a.z, 0.001);
                float below = q.a.x <= 0.0 ? 1.0 : smoothstep(q.a.x - soft, q.a.x, y);
                float above = q.a.y >= 1.0 ? 1.0 : 1.0 - smoothstep(q.a.y, q.a.y + soft, y);
                c = below * above;
            }
            if (q.inverted != 0) c = 1.0 - c;
            if (i == 0 || q.combine == 0) m = m + c - m * c;
            else if (q.combine == 1) m = m * (1.0 - c);
            else m = m * c;
        }
        return m;
    }

    kernel void spkLocalBlend(device ushort4* whole [[buffer(0)]], device const ushort4* layer [[buffer(1)]],
                              constant Head& h [[buffer(2)]], constant Part* parts [[buffer(3)]],
                              device const ushort4* src [[buffer(4)]],
                              texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]],
                              texture2d<float> t2 [[texture(2)]], texture2d<float> t3 [[texture(3)]],
                              uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= h.size.x || gid.y >= h.size.y) return;
        float k = maskAt((float2(gid) + 0.5) / float2(h.size), h, parts, src, t0, t1, t2, t3);
        if (k <= 0.0) return;
        uint i = gid.y * h.size.x + gid.x;
        float4 w = float4(whole[i]), l = float4(layer[i]);
        whole[i] = ushort4(clamp(w + (l - w) * k, 0.0, 65535.0) + 0.5);
    }

    kernel void spkLocalMask(device float* out [[buffer(0)]], constant Head& h [[buffer(2)]],
                             constant Part* parts [[buffer(3)]], device const ushort4* src [[buffer(4)]],
                             texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]],
                             texture2d<float> t2 [[texture(2)]], texture2d<float> t3 [[texture(3)]],
                             uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= h.size.x || gid.y >= h.size.y) return;
        out[gid.y * h.size.x + gid.x] = maskAt((float2(gid) + 0.5) / float2(h.size), h, parts, src, t0, t1, t2, t3);
    }
    """

    init(device: MTLDevice) throws {
        guard let queue = device.makeCommandQueue() else { throw Layer2Renderer.Failure.gpu("no command queue for local layers") }
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(source: Self.source, options: nil)
        guard let f = library.makeFunction(name: "spkLocalBlend"), let g = library.makeFunction(name: "spkLocalMask") else {
            throw Layer2Renderer.Failure.gpu("the local kernels are missing")
        }
        pass = try device.makeComputePipelineState(function: f)
        maskPass = try device.makeComputePipelineState(function: g)
        masks = SubjectMasks(device: device)
        brushes = BrushMasks(device: device)
    }

    /// `layer` blended into `whole` (both the finish pass's RGBA16 buffers at `source`'s size) through `l`'s mask.
    /// `source` is what the pass ran on — where subject / person masks are looked for and luminance is read.
    func blend(_ layer: MTLBuffer, into whole: MTLBuffer, source: Layer2Source, _ l: LocalAdjustment) throws {
        try run(pass, width: source.width, height: source.height, source: source, l) { encoder in
            encoder.setBuffer(whole, offset: 0, index: 0)
            encoder.setBuffer(layer, offset: 0, index: 1)
        }
    }

    /// Where `l` acts on `source`, as premultiplied red at ≤ 55 %, ≤ 768 px — the panel's 显示范围.
    func overlay(_ source: Layer2Source, _ l: LocalAdjustment) -> CGImage? {
        let scale = min(1, 768 / Double(max(source.width, source.height)))
        let w = max(1, Int(Double(source.width) * scale)), h = max(1, Int(Double(source.height) * scale))
        guard let out = device.makeBuffer(length: w * h * 4, options: .storageModeShared),
              (try? run(maskPass, width: w, height: h, source: source, l, { $0.setBuffer(out, offset: 0, index: 0) })) != nil
        else { return nil }
        let values = out.contents().assumingMemoryBound(to: Float.self)
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            let a = UInt8(min(max(values[i], 0), 1) * 140)
            rgba[i * 4] = a; rgba[i * 4 + 3] = a
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// One of the two kernels over a `width` × `height` grid with `l`'s parts, `bind` setting buffers 0 and 1.
    private func run(_ pipeline: MTLComputePipelineState, width: Int, height: Int, source: Layer2Source,
                     _ l: LocalAdjustment, _ bind: (MTLComputeCommandEncoder) -> Void) throws {
        var textures: [MTLTexture] = []
        var parts: [Part] = []
        for q in l.mask.prefix(LocalAdjustment.maxParts) {
            var slot: Int32 = 0
            if q.usesTexture {
                let t: MTLTexture = q.kind == .brush
                    ? brushes.texture(q.strokes, width: source.width, height: source.height) ?? masks.empty
                    : masks.mask(source, kind: q.kind) ?? masks.empty
                slot = Int32(textures.count)
                textures.append(t)
            }
            let kind: Int32 = switch q.kind {
            case .linear: 0
            case .radial: 1
            case .subject, .person, .brush, .sky: 2
            case .luminance: 3
            }
            let combine: Int32 = switch q.combine { case .add: 0; case .subtract: 1; case .intersect: 2 }
            let a: SIMD4<Float> = switch q.kind {
            case .linear: SIMD4(Float(q.x0), Float(q.y0), Float(q.x1), Float(q.y1))
            case .luminance: SIMD4(Float(q.lumLow), Float(q.lumHigh), Float(q.lumSoft), 0)
            default: SIMD4(Float(q.cx), Float(q.cy), Float(q.rx), Float(q.ry))
            }
            parts.append(Part(kind: kind, combine: combine, inverted: q.inverted ? 1 : 0, slot: slot,
                              a: a, b: SIMD4(Float(q.feather), 0, 0, 0)))
        }
        var head = Head(size: SIMD2(UInt32(width), UInt32(height)),
                        sourceSize: SIMD2(UInt32(source.width), UInt32(source.height)), count: Int32(parts.count))
        guard !parts.isEmpty, let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
            throw Layer2Renderer.Failure.gpu("the local blend could not be encoded")
        }
        encoder.setComputePipelineState(pipeline)
        bind(encoder)
        encoder.setBytes(&head, length: MemoryLayout<Head>.stride, index: 2)
        encoder.setBytes(parts, length: MemoryLayout<Part>.stride * parts.count, index: 3)
        encoder.setBuffer(source.buffer, offset: 0, index: 4)
        for i in 0..<4 { encoder.setTexture(i < textures.count ? textures[i] : masks.empty, index: i) }
        let tw = pipeline.threadExecutionWidth, th = max(1, pipeline.maxTotalThreadsPerThreadgroup / tw)
        encoder.dispatchThreadgroups(MTLSize(width: (width + tw - 1) / tw, height: (height + th - 1) / th, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: tw, height: th, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw Layer2Renderer.Failure.gpu("the local blend failed: \(error.localizedDescription)") }
    }
}

// MARK: - masks Vision finds

/// The subject or the people in a picture as a soft mask texture (r32Float, at Vision's own resolution, sampled
/// bilinearly by the blend). Found once per picture: keyed by its size and a sample of its pixels, so slider moves over
/// the same source hit the cache while the export's full-size source gets its own. Nothing found → an empty mask.
final class SubjectMasks: @unchecked Sendable {
    private let device: MTLDevice
    let empty: MTLTexture
    private let lock = NSLock()
    private var cache: [(key: Int, texture: MTLTexture)] = []

    init(device: MTLDevice) {
        self.device = device
        empty = Self.texture(device, [0], width: 1, height: 1)!
    }

    func mask(_ source: Layer2Source, kind: LocalAdjustment.Kind) -> MTLTexture? {
        let key = Self.key(source, kind: kind)
        lock.lock()
        if let hit = cache.first(where: { $0.key == key }) { lock.unlock(); return hit.texture }
        lock.unlock()
        let found = Self.find(source, kind: kind, device: device) ?? empty
        lock.lock()
        cache.append((key, found))
        if cache.count > 6 { cache.removeFirst() }
        lock.unlock()
        return found
    }

    private static func key(_ source: Layer2Source, kind: LocalAdjustment.Kind) -> Int {
        var h = Hasher()
        h.combine(source.width); h.combine(source.height); h.combine(kind)
        let px = source.buffer.contents().assumingMemoryBound(to: UInt64.self), n = source.width * source.height
        for i in 0..<256 { h.combine(px[(i &* 7_919 &+ i * n / 256) % n]) }
        return h.finalize()
    }

    /// Vision on an 8-bit copy at ≤ 1024 px (its models run smaller anyway; a 25 MP 16-bit hand-over would cost memory
    /// the export has not got).
    private static func find(_ source: Layer2Source, kind: LocalAdjustment.Kind, device: MTLDevice) -> MTLTexture? {
        let person = kind == .person
        let scale = min(1, (kind == .sky ? 512 : 1024) / Double(max(source.width, source.height)))
        let w = max(1, Int(Double(source.width) * scale)), h = max(1, Int(Double(source.height) * scale))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let provider = CGDataProvider(dataInfo: nil, data: source.buffer.contents(), size: source.bytes,
                                            releaseData: { _, _, _ in }),
              let full = CGImage(width: source.width, height: source.height, bitsPerComponent: 16, bitsPerPixel: 64,
                                 bytesPerRow: source.width * 8, space: space,
                                 bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder16Little.rawValue
                                                          | CGImageAlphaInfo.noneSkipLast.rawValue),
                                 provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(full, in: CGRect(x: 0, y: 0, width: w, height: h))
        if kind == .sky, let data = ctx.data {
            // RGBA rows padded to `bytesPerRow`: packed for the finder.
            let row = ctx.bytesPerRow, p = data.assumingMemoryBound(to: UInt8.self)
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            for yy in 0..<h { for x in 0..<w * 4 { rgba[yy * w * 4 + x] = p[yy * row + x] } }
            let m = SkyMask.find(rgba: rgba, width: w, height: h)
            NSLog("SpektraLab mask sky %dx%d, %.0f%% sky", w, h, m.reduce(0, +) / Float(max(m.count, 1)) * 100)
            return texture(device, m, width: w, height: h)
        }
        guard let small = ctx.makeImage() else { return nil }
        let handler = VNImageRequestHandler(cgImage: small)
        let started = Date()
        defer { NSLog("SpektraLab mask %@ %dx%d %.0f ms", person ? "person" : "subject", w, h, Date().timeIntervalSince(started) * 1000) }
        do {
            let buffer: CVPixelBuffer?
            if person {
                let r = VNGeneratePersonSegmentationRequest()
                r.qualityLevel = .accurate
                r.outputPixelFormat = kCVPixelFormatType_OneComponent32Float
                try handler.perform([r])
                buffer = r.results?.first?.pixelBuffer
            } else {
                let r = VNGenerateForegroundInstanceMaskRequest()
                try handler.perform([r])
                if let o = r.results?.first { buffer = try o.generateMask(forInstances: o.allInstances) } else { buffer = nil }
            }
            guard let buffer else { return nil }
            return floatTexture(buffer, device: device)
        } catch {
            NSLog("SpektraLab mask failed: %@", "\(error)")
            return nil
        }
    }

    private static func floatTexture(_ b: CVPixelBuffer, device: MTLDevice) -> MTLTexture? {
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_OneComponent32Float else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        guard let base = CVPixelBufferGetBaseAddress(b) else { return nil }
        var values = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let line = (base + y * row).assumingMemoryBound(to: Float.self)
            for x in 0..<w { values[y * w + x] = min(max(line[x], 0), 1) }
        }
        return texture(device, values, width: w, height: h)
    }

    private static func texture(_ device: MTLDevice, _ values: [Float], width: Int, height: Int) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: width, height: height, mipmapped: false)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        values.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                                           withBytes: $0.baseAddress!, bytesPerRow: width * 4) }
        return t
    }
}

// MARK: - painted masks

/// A brush part's strokes drawn into an 8-bit coverage texture at ≤ 2048 px on the picture's shape, cached by the strokes
/// and the size (each new stroke draws the lot again: a few ms for a few dozen strokes).
/// Paint: v ← v + α(1 − v) (white over, normal blend); erase: v ← v(1 − α) (black over) — on a grey bitmap the
/// normal blend is exactly upstream's two fixed-function blends.
final class BrushMasks: @unchecked Sendable {
    static let longEdge = 2048
    private let device: MTLDevice
    private let lock = NSLock()
    private var cache: [(key: Int, texture: MTLTexture)] = []

    init(device: MTLDevice) { self.device = device }

    func texture(_ strokes: [BrushStroke], width: Int, height: Int) -> MTLTexture? {
        let k = min(1, Double(Self.longEdge) / Double(max(width, height, 1)))
        let w = max(1, Int((Double(width) * k).rounded())), h = max(1, Int((Double(height) * k).rounded()))
        var hasher = Hasher(); hasher.combine(strokes); hasher.combine(w); hasher.combine(h)
        let key = hasher.finalize()
        lock.lock()
        if let hit = cache.first(where: { $0.key == key }) { lock.unlock(); return hit.texture }
        lock.unlock()
        var pixels = Self.raster(strokes, width: w, height: h)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        pixels.withUnsafeMutableBytes { t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                                                  withBytes: $0.baseAddress!, bytesPerRow: w) }
        lock.lock()
        cache.append((key, t))
        if cache.count > 6 { cache.removeFirst() }
        lock.unlock()
        return t
    }

    /// The strokes as coverage bytes, top row first.
    nonisolated static func raster(_ strokes: [BrushStroke], width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let gray = CGColorSpaceCreateDeviceGray()
        pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            let long = Double(max(width, height))
            for s in strokes {
                guard let gradient = dab(s, gray: gray) else { continue }
                let r = max(s.radius * long, 0.5), step = max(0.1 * r, 0.5)
                // Points in picture fractions, y down; the bitmap's y runs up from its last row (its memory starts at the top).
                var points: [CGPoint] = []
                var i = 0
                while i + 1 < s.points.count {
                    points.append(CGPoint(x: s.points[i] * Double(width), y: (1 - s.points[i + 1]) * Double(height)))
                    i += 2
                }
                guard let first = points.first else { continue }
                func draw(_ c: CGPoint) {
                    ctx.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
                }
                draw(first)
                var carried = 0.0      // distance walked since the last dab
                for (a, b) in zip(points, points.dropFirst()) {
                    let len = hypot(b.x - a.x, b.y - a.y)
                    guard len > 0 else { continue }
                    var at = step - carried
                    while at <= len {
                        draw(CGPoint(x: a.x + (b.x - a.x) * at / len, y: a.y + (b.y - a.y) * at / len))
                        at += step
                    }
                    carried = len - (at - step)
                }
            }
        }
        return pixels
    }

    /// One dab: α(ρ) = α₀ (1 − smoothstep(hardness, 1, ρ)), white to paint, black to erase.
    private static func dab(_ s: BrushStroke, gray: CGColorSpace) -> CGGradient? {
        let a0 = s.dabAlpha, h = min(max(s.hardness, 0), 0.999), v: Double = s.erase ? 0 : 1
        var components: [CGFloat] = [v, a0]
        var locations: [CGFloat] = [0]
        for k in 0...8 {
            let rho = h + (1 - h) * Double(k) / 8, t = (rho - h) / (1 - h)
            components += [v, a0 * (1 - t * t * (3 - 2 * t))]
            locations.append(rho)
        }
        return CGGradient(colorSpace: gray, colorComponents: components, locations: locations, count: locations.count)
    }
}
