//  ClipPixels.swift — a video frame into what the engine is handed, and its print back into a video frame, on the GPU: Apple Log
//  (10-bit Y'CbCr, 4:2:0 or 4:2:2) → linear ProPhoto floats; 16-bit Display P3 → Y'CbCr in Rec. 709 or P3.

import AVFoundation
import CoreVideo
import Metal
import simd

final class ClipPixels: @unchecked Sendable {
    private let device: MTLDevice, queue: MTLCommandQueue, cache: CVMetalTextureCache
    private let into: MTLComputePipelineState, luma: MTLComputePipelineState, chroma: MTLComputePipelineState

    init(device: MTLDevice) throws {
        self.device = device
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let cache, let queue = device.makeCommandQueue() else { throw Layer2Renderer.Failure.gpu("no texture cache for video") }
        (self.cache, self.queue) = (cache, queue)
        let library = try device.makeLibrary(source: Self.source, options: nil)
        func pipeline(_ name: String) throws -> MTLComputePipelineState {
            guard let f = library.makeFunction(name: name) else { throw Layer2Renderer.Failure.gpu("no \(name)") }
            return try device.makeComputePipelineState(function: f)
        }
        (into, luma, chroma) = (try pipeline("clipIn"), try pipeline("clipLuma"), try pipeline("clipChroma"))
    }

    /// `out` holds width × height × 3 floats, top row first.
    func scene(_ frame: CVPixelBuffer, wide: Bool, into out: MTLBuffer) throws {
        let y = try plane(frame, 0, .r16Unorm, .shaderRead), c = try plane(frame, 1, .rg16Unorm, .shaderRead)
        var u = In(matrix: AppleLog.toProPhoto(wide: wide), width: UInt32(y.width), tall: c.height == y.height ? 1 : 0)
        try run { e in
            e.setComputePipelineState(into)
            e.setTexture(y, index: 0); e.setTexture(c, index: 1)
            e.setBuffer(out, offset: 0, index: 0); e.setBytes(&u, length: MemoryLayout<In>.stride, index: 1)
            Self.dispatch(e, into, y.width, y.height)
        }
    }

    /// `print` (Display P3, sRGB's curve) into a frame of the encoder's, tagged with what it is.
    func write(_ print: Layer2Source, to frame: CVPixelBuffer, p3: Bool) throws {
        let ten = CVPixelBufferGetPixelFormatType(frame) != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let y = try plane(frame, 0, ten ? .r16Unorm : .r8Unorm, .shaderWrite), c = try plane(frame, 1, ten ? .rg16Unorm : .rg8Unorm, .shaderWrite)
        let m = Layer2LUT.rec709.inverse * Layer2LUT.p3
        var u = Out(matrix: simd_float3x3(columns: (SIMD3<Float>(m.columns.0), SIMD3<Float>(m.columns.1), SIMD3<Float>(m.columns.2))),
                    width: UInt32(print.width), height: UInt32(print.height), ten: ten ? 1 : 0, tall: c.height == y.height ? 1 : 0, p3: p3 ? 1 : 0)
        try run { e in
            e.setBuffer(print.buffer, offset: 0, index: 0); e.setBytes(&u, length: MemoryLayout<Out>.stride, index: 1)
            for (p, t) in [(luma, y), (chroma, c)] {
                e.setComputePipelineState(p)
                e.setTexture(t, index: 0)
                Self.dispatch(e, p, t.width, t.height)
            }
        }
        for (key, value) in Self.tags(p3: p3) { CVBufferSetAttachment(frame, key, value, .shouldPropagate) }
    }

    /// P3 goes with sRGB's curve: tagged with Rec. 709's, iOS shows it by sRGB's and a Mac by a power of 1.96 (measured), a
    /// different brightness on each.
    static func tags(p3: Bool) -> [(CFString, CFString)] {
        [(kCVImageBufferColorPrimariesKey, p3 ? kCVImageBufferColorPrimaries_P3_D65 : kCVImageBufferColorPrimaries_ITU_R_709_2),
         (kCVImageBufferTransferFunctionKey, p3 ? kCVImageBufferTransferFunction_sRGB : kCVImageBufferTransferFunction_ITU_R_709_2),
         (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)]
    }
    /// The same for a file (`AVVideoColorPropertiesKey`).
    static func properties(p3: Bool) -> [String: String] {
        [AVVideoColorPrimariesKey: p3 ? AVVideoColorPrimaries_P3_D65 : AVVideoColorPrimaries_ITU_R_709_2,
         AVVideoTransferFunctionKey: p3 ? AVVideoTransferFunction_IEC_sRGB : AVVideoTransferFunction_ITU_R_709_2,
         AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    }

    private func plane(_ frame: CVPixelBuffer, _ i: Int, _ format: MTLPixelFormat, _ usage: MTLTextureUsage) throws -> MTLTexture {
        var t: CVMetalTexture?
        let how = [kCVMetalTextureUsage: usage.rawValue] as CFDictionary
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, frame, how, format, CVPixelBufferGetWidthOfPlane(frame, i),
                                                  CVPixelBufferGetHeightOfPlane(frame, i), i, &t)
        guard let t, let texture = CVMetalTextureGetTexture(t) else { throw Layer2Renderer.Failure.gpu("no texture over plane \(i) of a video frame") }
        return texture
    }

    private func run(_ encode: (MTLComputeCommandEncoder) -> Void) throws {
        guard let commands = queue.makeCommandBuffer(), let e = commands.makeComputeCommandEncoder() else { throw Layer2Renderer.Failure.gpu("no command buffer for video") }
        encode(e)
        e.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw Layer2Renderer.Failure.gpu("a video frame: \(error.localizedDescription)") }
    }

    private static func dispatch(_ e: MTLComputeCommandEncoder, _ p: MTLComputePipelineState, _ w: Int, _ h: Int) {
        let side = p.threadExecutionWidth
        e.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: side, height: max(1, p.maxTotalThreadsPerThreadgroup / side), depth: 1))
    }

    private struct In { var matrix: simd_float3x3; var width: UInt32; var tall: UInt32 }
    private struct Out { var matrix: simd_float3x3; var width: UInt32; var height: UInt32; var ten: UInt32; var tall: UInt32; var p3: UInt32 }

    /// Chroma stands on the left luma pixel of its pair and, in 4:2:0, between two rows. The system shows video tagged Rec. 709
    /// with a power of 1.961 and a straight toe (measured from its own colour space), so that is the curve written.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct In { float3x3 m; uint width; uint tall; };
    struct Out { float3x3 m; uint width; uint height; uint ten; uint tall; uint p3; };

    static float unlog(float p) {
        const float r0 = -0.05641088f, rt = 0.01f, c = 47.28711236f;
        if (p >= c * (rt - r0) * (rt - r0)) return exp2((p - 0.69336945f) / 0.08550479f) - 0.00964052f;
        return p > 0.0f ? sqrt(p / c) + r0 : r0;
    }
    kernel void clipIn(texture2d<float, access::read> luma [[texture(0)]], texture2d<float, access::sample> chroma [[texture(1)]],
                       device packed_float3 *out [[buffer(0)]], constant In &u [[buffer(1)]], uint2 at [[thread_position_in_grid]]) {
        constexpr sampler s(coord::pixel, address::clamp_to_edge, filter::linear);
        const float k = 65535.0f / 64.0f;
        float y = (luma.read(at).r * k - 64.0f) / 876.0f;
        float2 c = (chroma.sample(s, float2(float(at.x) * 0.5f + 0.5f, u.tall ? float(at.y) + 0.5f : (float(at.y) + 0.5f) * 0.5f)).rg * k - 512.0f) / 896.0f;
        float3 code = float3(y + 1.4746f * c.y, y - 0.16455313f * c.x - 0.57135313f * c.y, y + 1.8814f * c.x);
        float3 light = float3(unlog(code.r), unlog(code.g), unlog(code.b));
        out[at.y * u.width + at.x] = packed_float3(max(u.m * light, 0.0f));
    }

    static float3 shown(device const ushort *src, constant Out &u, int x, int y) {
        uint i = (uint(clamp(y, 0, int(u.height) - 1)) * u.width + uint(clamp(x, 0, int(u.width) - 1))) * 4u;
        float3 v = float3(src[i], src[i + 1u], src[i + 2u]) / 65535.0f;
        if (u.p3) return v;
        float3 l = u.m * select(pow((v + 0.055f) / 1.055f, 2.4f), v / 12.92f, v <= 0.04045f);
        l = saturate(l);
        return select(pow(l, 1.0f / 1.961f), l * 16.0f, l < 0.0035f);
    }
    static float lumaOf(float3 c) { return dot(c, float3(0.2126f, 0.7152f, 0.0722f)); }

    kernel void clipLuma(device const ushort *src [[buffer(0)]], constant Out &u [[buffer(1)]],
                         texture2d<float, access::write> out [[texture(0)]], uint2 at [[thread_position_in_grid]]) {
        float y = lumaOf(shown(src, u, int(at.x), int(at.y)));
        out.write(float4(u.ten ? round(64.0f + 876.0f * y) * 64.0f / 65535.0f : (16.0f + 219.0f * y) / 255.0f), at);
    }
    kernel void clipChroma(device const ushort *src [[buffer(0)]], constant Out &u [[buffer(1)]],
                           texture2d<float, access::write> out [[texture(0)]], uint2 at [[thread_position_in_grid]]) {
        float3 sum = 0.0f;
        int rows = u.tall ? 1 : 2, x = int(at.x) * 2, y = int(at.y) * rows;
        for (int j = 0; j < rows; j++)
            sum += shown(src, u, x - 1, y + j) * 0.25f + shown(src, u, x, y + j) * 0.5f + shown(src, u, x + 1, y + j) * 0.25f;
        sum /= float(rows);
        float l = lumaOf(sum);
        float2 c = float2((sum.b - l) / 1.8556f, (sum.r - l) / 1.5748f);
        c = u.ten ? round(512.0f + 896.0f * c) * 64.0f / 65535.0f : (128.0f + 224.0f * c) / 255.0f;
        out.write(float4(c.x, c.y, 0.0f, 0.0f), at);
    }
    """
}
