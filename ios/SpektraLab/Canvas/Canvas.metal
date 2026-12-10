//  Canvas.metal — the editor canvas's shaders (`CanvasRenderer`). Built by Xcode into the app's own metallib, apart
//  from the engine's kernels (`build-engine.sh`, safe math).

#include <metal_stdlib>
using namespace metal;

struct CanvasVertexOut {
    float4 position [[position]];
    float2 ndc;          // the fragment's place in normalised device coordinates, y up
};

/// One triangle twice the view's size, clipped to it: no vertex buffer.
vertex CanvasVertexOut canvasVertex(uint id [[vertex_id]]) {
    const float2 corners[3] = {float2(-1, -1), float2(3, -1), float2(-1, 3)};
    CanvasVertexOut out;
    out.position = float4(corners[id], 0, 1);
    out.ndc = corners[id];
    return out;
}

/// The sRGB curve (Display P3 shares it), decode and encode.
static float toLinear(float v) {
    v = max(v, 0.0f);
    return v <= 0.04045f ? v / 12.92f : pow((v + 0.055f) / 1.055f, 2.4f);
}
static float toEncoded(float v) {
    v = max(v, 0.0f);
    return v <= 0.0031308f ? v * 12.92f : 1.055f * pow(v, 1.0f / 2.4f) - 0.055f;
}
static float3 toLinear(float3 c) { return float3(toLinear(c.r), toLinear(c.g), toLinear(c.b)); }
static float3 toEncoded(float3 c) { return float3(toEncoded(c.r), toEncoded(c.g), toEncoded(c.b)); }

/// Enable HDR (upstream `HDRRendition`'s kernels, `HDRGrainGain.log2Gain`): the session's tables and the
/// screen's share of them. `mode` 0 draws the SDR picture, clamped; 1 the curve; 2 a slide's gain texture.
struct CanvasHDR {
    float lo, hi, top, kappa;
    float rhoMax, tau, weight, mode;
};

/// log2 of a pixel's linear luminance (Rec. 709 / sRGB primaries: the preview session's space).
kernel void canvasLog2Y(texture2d<float, access::read> source [[texture(0)]],
                        texture2d<float, access::write> out [[texture(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    float y = dot(toLinear(source.read(gid).rgb), float3(0.2126, 0.7152, 0.0722));
    out.write(float4(log2(max(y, 1e-30)), 0, 0, 0), gid);
}

/// A table of 256 over [lo, hi], read linearly (the kernels' own reading).
static float tableAt(constant float* t, float x, float lo, float hi) {
    float u = clamp((x - lo) / (hi - lo), 0.0f, 1.0f) * 255.0f;
    int i0 = min(int(floor(u)), 254);
    return mix(t[i0], t[i0 + 1], u - float(i0));
}

/// `rect` = the picture's left, right, bottom, top in normalised device coordinates; outside it, the clear colour.
fragment float4 canvasFragment(CanvasVertexOut in [[stage_in]],
                               texture2d<float> picture [[texture(0)]],
                               texture2d<float> second [[texture(1)]],
                               constant float4& rect [[buffer(0)]],
                               constant CanvasHDR& hdr [[buffer(1)]],
                               constant float* tables [[buffer(2)]]) {
    float2 p = in.ndc;
    if (p.x < rect.x || p.x > rect.y || p.y < rect.z || p.y > rect.w) discard_fragment();
    float2 uv = float2((p.x - rect.x) / (rect.y - rect.x), (rect.w - p.y) / (rect.w - rect.z));
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float3 rgb = picture.sample(smooth, uv).rgb;
    if (hdr.mode < 0.5) return float4(clamp(rgb, 0.0, 1.0), 1);

    float3 lin = toLinear(rgb);
    float gain;
    if (hdr.mode > 1.5) {
        // A slide: the gain is the ratio of its two renditions, in `second`.
        gain = clamp(second.sample(smooth, uv).r, 0.0f, hdr.top);
    } else {
        // log2 gain = Ks(L') + κ·clamp(ρ(L'), 0, ρmax)·(log2 Y − L'), L' the local tone (`second`) held within τ.
        float l2y = log2(max(dot(lin, float3(0.2126, 0.7152, 0.0722)), 1e-30));
        float L = l2y - clamp(l2y - second.sample(smooth, uv).r, -hdr.tau, hdr.tau);
        float rho = clamp(tableAt(tables + 256, L, hdr.lo, hdr.hi), 0.0f, hdr.rhoMax);
        gain = clamp(tableAt(tables, L, hdr.lo, hdr.hi) + hdr.kappa * rho * (l2y - L), 0.0f, hdr.top);
    }
    return float4(toEncoded(lin * exp2(hdr.weight * gain)), 1);
}
