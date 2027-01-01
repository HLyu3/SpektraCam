//  SonyLens.swift — 镜头校正 for Sony's RAWs. Core Image has none for them (`isLensCorrectionSupported` is false), but the
//  camera writes the distortion its own JPEG is corrected by into the ARW, in steps from the middle to the corner. What the
//  numbers mean is what darktable and Sony's Imaging Edge take them for.
//  The file's numbers for shading and colour fringes are left alone: the camera has mostly applied those to the RAW itself.
//  Measured on an A7 III file: 0.1 EV of shading and 0.2 px of red fringe were left in the corners, and applying them
//  made the corners too bright and the fringe 0.7 px the other way.

import CoreImage
import Foundation

enum SonyLens {
    /// How much further from the middle the file has a point than a straight picture would, at `(i + 0.5) / (count - 1)` of
    /// the way to the corner. Nil when `data` is no Sony RAW, or its lens needs nothing.
    static func distortion(in data: Data) -> [Double]? {
        func u16(_ at: Int) -> Int? {
            guard at >= 0, at + 2 <= data.count else { return nil }
            return Int(data[data.startIndex + at]) | Int(data[data.startIndex + at + 1]) << 8
        }
        func u32(_ at: Int) -> Int? { u16(at).flatMap { low in u16(at + 2).map { low | $0 << 16 } } }
        /// A tag's count of values and where they start.
        func find(_ tag: Int, in directory: Int, size: Int) -> (count: Int, at: Int)? {
            for k in 0..<(u16(directory) ?? 0) {
                let entry = directory + 2 + 12 * k
                guard u16(entry) == tag, let count = u32(entry + 4) else { continue }
                return count * size <= 4 ? (count, entry + 8) : u32(entry + 8).map { (count, $0) }
            }
            return nil
        }
        guard data.starts(with: [0x49, 0x49, 0x2A, 0x00]), let first = u32(4),
              let maker = find(0x010F, in: first, size: 1), u32(maker.at) == 0x594E_4F53,        // "SONY"
              let subs = find(0x014A, in: first, size: 4) else { return nil }
        for k in 0..<min(subs.count, 8) {
            // The list starts with its own length.
            guard let sub = u32(subs.at + 4 * k), let list = find(0x7037, in: sub, size: 2),
                  let n = u16(list.at), (2...16).contains(n), list.count > n else { continue }
            let steps = (1...n).compactMap { u16(list.at + 2 * $0).map { 1 + Double(Int16(truncatingIfNeeded: $0)) / 16384 } }
            return steps.count == n && steps.contains { $0 != 1 } ? steps : nil
        }
        return nil
    }

    /// `steps` at `r`, 1 = the corner.
    static func at(_ r: Double, _ steps: [Double]) -> Double {
        let x = min(max(r * Double(steps.count - 1) - 0.5, 0), Double(steps.count - 1)), i = min(Int(x), steps.count - 2)
        return steps[i] + (steps[i + 1] - steps[i]) * (x - Double(i))
    }

    /// The least enlargement that leaves no empty edge. `side`: half the short side, in half diagonals.
    static func enlargement(_ steps: [Double], side: Double) -> Double {
        var scale = 1.0
        for _ in 0..<8 { scale = (0...40).map { at((side + (1 - side) * Double($0) / 40) / scale, steps) }.max() ?? 1 }
        return scale
    }

    /// `image`, the whole picture of the file `data`, as the lens should have drawn it: the same size, no empty edges.
    static func corrected(_ image: CIImage, data: Data) -> CIImage {
        guard UserDefaults.standard.object(forKey: "SpektraLab.lensCorrection") as? Bool ?? true,
              let steps = distortion(in: data), let kernel else { return image }
        let e = image.extent, corner = hypot(e.width, e.height) / 2
        let scale = enlargement(steps, side: min(e.width, e.height) / 2 / corner)
        let all = (0..<16).map { CGFloat(steps[min($0, steps.count - 1)] / scale) }
        let vectors = (0..<4).map { CIVector(x: all[$0 * 4], y: all[$0 * 4 + 1], z: all[$0 * 4 + 2], w: all[$0 * 4 + 3]) }
        let shift = stride(from: 0.0, through: 1, by: 0.02).map { abs(at($0 / scale, steps) / scale - 1) * $0 }.max()! * corner
        let middle = CIVector(x: e.midX, y: e.midY, z: CGFloat(steps.count - 1) / (corner * scale))
        return kernel.apply(extent: e, roiCallback: { _, rect in rect.insetBy(dx: -shift - 4, dy: -shift - 4) },
                            arguments: [image.clampedToExtent(), middle] + vectors) ?? image
    }

    /// Catmull-Rom, held to the four nearest pixels (it overshoots beside a highlight).
    private static let kernel: CIKernel? = {
        let source = """
        #include <CoreImage/CoreImage.h>
        using namespace metal;
        static float4 weights(float t) {
            float a = t * t, b = a * t;
            return float4(-0.5f * t + a - 0.5f * b, 1.0f - 2.5f * a + 1.5f * b, 0.5f * t + 2.0f * a - 1.5f * b, 0.5f * b - 0.5f * a);
        }
        [[ stitchable ]] float4 spkSonyLens(coreimage::sampler s, float3 middle, float4 a, float4 b, float4 c, float4 d,
                                            coreimage::destination dest) {
            const float k[16] = { a.x, a.y, a.z, a.w, b.x, b.y, b.z, b.w, c.x, c.y, c.z, c.w, d.x, d.y, d.z, d.w };
            float2 p = dest.coord() - middle.xy;
            float x = max(length(p) * middle.z - 0.5f, 0.0f);
            int n = clamp(int(x), 0, 14);
            p = middle.xy + p * mix(k[n], k[n + 1], min(x - float(n), 1.0f));
            float2 cell = floor(p - 0.5f), t = p - 0.5f - cell;
            float4 wx = weights(t.x), wy = weights(t.y), sum = 0.0f, low = INFINITY, high = -INFINITY;
            for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) {
                float4 v = s.sample(s.transform(cell + float2(i, j) - 0.5f));
                sum += wx[i] * wy[j] * v;
                if ((i == 1 || i == 2) && (j == 1 || j == 2)) { low = min(low, v); high = max(high, v); }
            }
            return clamp(sum, low, high);
        }
        """
        do { return try CIKernel.kernels(withMetalString: source).first } catch {
            NSLog("SpektraLab Sony lens kernel: %@", String(describing: error))
            return nil
        }
    }()
}
