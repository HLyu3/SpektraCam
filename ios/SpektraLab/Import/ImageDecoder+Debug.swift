//  ImageDecoder+Debug.swift — DEBUG-only measurements on the decoder (viewfinder calibration, LibRaw checks).

#if DEBUG
import Foundation
import CoreImage
import UniformTypeIdentifiers

extension ImageDecoder {
    /// Apple's default rendering of a RAW and our linear decode, both linear ProPhoto RGB at our decode's size.
    /// `picture`: another rendering of the same scene (a viewfinder frame) instead of Apple's develop of the file;
    /// it is turned to whichever quarter turn lines up best.
    static func debugApplePair(data: Data, typeHint: UTType?, longEdge: Int, picture: CIImage? = nil) -> (a: [Float], s: [Float])? {
        guard let ours = try? decode(data: data, maxLongEdge: longEdge, typeHint: typeHint) else { return nil }
        guard let picture else {
            guard let apple = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
            return debugPair(apple, ours)
        }
        let turns: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let tries = turns.compactMap { debugPair(picture.oriented($0), ours, aspectTolerance: 0.2) }
        func error(_ p: (a: [Float], s: [Float])) -> Double {
            var e = 0.0
            for i in stride(from: 1, to: p.a.count, by: 3) { e += abs(Double(log2(max(p.a[i], 1e-4)) - log2(max(p.s[i], 1e-4)))) }
            return e
        }
        return tries.min { error($0) < error($1) }
    }

    /// The viewfinder's meter (from the frame's luma levels) against the engine's formula on the RAW decode.
    static func debugMeterCompare(frame: CIImage, data: Data, method: String) -> String {
        guard let ours = try? decode(data: data, maxLongEdge: 512, typeHint: .rawImage) else { return "no decode" }
        let k = 256 / max(frame.extent.width, frame.extent.height)
        let small = frame.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let e = small.extent.integral, w = Int(e.width), h = Int(e.height)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        CIContext().render(small, toBitmap: &px, rowBytes: w * 4, bounds: e, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        var levels = [Int](repeating: 0, count: 256)
        for i in 0..<(w * h) { levels[min(255, (Int(px[i * 4]) * 54 + Int(px[i * 4 + 1]) * 183 + Int(px[i * 4 + 2]) * 19) >> 8)] += 1 }
        let viewfinder = ViewfinderCalibration.meterEV(counts: levels, method: method) ?? .nan
        // The engine's exposure_evs_from on the decode.
        var y = ours.pixels.withUnsafeBufferPointer { p in stride(from: 0, to: p.count, by: 3).map { max(Double(0.288 * p[$0] + 0.712 * p[$0 + 1]), 1e-6) } }
        y.sort()
        func q(_ f: Double) -> Double { y[Int(f * Double(y.count - 1))] }
        let p1 = q(0.01), p99 = q(0.99)
        let trimmed = y.filter { $0 >= p1 && $0 <= p99 }
        let balanced = -log2(exp(trimmed.map { log($0) }.reduce(0, +) / Double(trimmed.count)) / 0.184)
        let highlights = min(max(log2(0.184 * pow(2, 2.5) / q(0.995)), balanced - 3), balanced)
        return String(format: "viewfinder %@ %+.2f EV · engine balanced %+.2f, protect_highlights %+.2f", method, viewfinder, balanced, highlights)
    }

    static func debugPair(_ apple: CIImage, _ ours: DecodedFrame, aspectTolerance: CGFloat = 0.01) -> (a: [Float], s: [Float])? {
        guard let space = linearProPhoto else { return nil }
        let w = ours.width, h = ours.height, e = apple.extent
        guard abs((e.width / e.height) / (CGFloat(w) / CGFloat(h)) - 1) < aspectTolerance else { return nil }
        let fitted = apple.transformed(by: CGAffineTransform(translationX: -e.origin.x, y: -e.origin.y)
            .concatenating(CGAffineTransform(scaleX: CGFloat(w) / e.width, y: CGFloat(h) / e.height)))
        var px = [Float](repeating: 0, count: w * h * 4)
        CIContext(options: [.cacheIntermediates: false]).render(fitted, toBitmap: &px, rowBytes: w * 16,
            bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: space)
        let s = ours.pixels.withUnsafeBufferPointer { Array($0) }
        // Row order: whichever of top-down or bottom-up lines up with our decode.
        func rows(_ flipped: Bool) -> [Float] {
            var a = [Float](repeating: 0, count: w * h * 3)
            for y in 0..<h { for x in 0..<w { for c in 0..<3 { a[(y * w + x) * 3 + c] = px[((flipped ? h - 1 - y : y) * w + x) * 4 + c] } } }
            return a
        }
        func error(_ a: [Float]) -> Double {
            var e = 0.0
            for i in stride(from: 1, to: a.count, by: 3) { e += abs(Double(log2(max(a[i], 1e-4)) - log2(max(s[i], 1e-4)))) }
            return e
        }
        let top = rows(false), bottom = rows(true)
        return (error(top) <= error(bottom) ? top : bottom, s)
    }

    /// Fit Apple's rendering → scene: a tone curve on luminance (log2, normalised at Apple's 0.18) and a chroma gain
    /// per luminance band. Each photo's scene level is set so Apple's 0.18 band maps to 0.18.
    static func debugFitLook(_ pairs: [(a: [Float], s: [Float])]) -> String {
        func lum(_ p: [Float], _ i: Int) -> Float { 0.288 * p[i] + 0.712 * p[i + 1] }
        let lo: Float = -7, step: Float = 0.5, bins = 17          // log2 Y from -7 to +1
        var curve = [[Float]](repeating: [], count: bins)
        var num = [Double](repeating: 0, count: bins), den = num
        var flip = 0.0, straight = 0.0
        for (a, s) in pairs {
            // Orientation sanity: correlation of the luminance maps.
            var ss = 0.0, sa = 0.0, sab = 0.0, saa = 0.0, sbb = 0.0, n = 0.0
            for i in stride(from: 0, to: a.count, by: 3) {
                let x = Double(log2(max(lum(a, i), 1e-5))), y = Double(log2(max(lum(s, i), 1e-5)))
                ss += y; sa += x; sab += x * y; saa += x * x; sbb += y * y; n += 1
            }
            let r = (sab - sa * ss / n) / ((saa - sa * sa / n) * (sbb - ss * ss / n)).squareRoot()
            if r < 0.7 { flip += 1; continue } else { straight += 1 }
            var mids: [Float] = []
            for i in stride(from: 0, to: a.count, by: 3) {
                let ya = lum(a, i), ys = lum(s, i)
                if ya > 0.15, ya < 0.22, ys > 1e-5 { mids.append(log2(ys / 0.18)) }
            }
            guard mids.count > 20 else { continue }
            let offset = mids.sorted()[mids.count / 2]
            for i in stride(from: 0, to: a.count, by: 3) {
                let ya = lum(a, i), ys = lum(s, i) / Float(exp2(Double(offset)))
                guard ya > 1e-4, ys > 1e-5, max(a[i], a[i + 1], a[i + 2]) < 0.98 else { continue }
                let b = Int((log2(ya) - lo) / step + 0.5)
                guard b >= 0, b < bins else { continue }
                curve[b].append(log2(ys))
                let ya1 = Double(ya), ys1 = Double(lum(s, i) )
                for c in 0..<3 {
                    let ca = Double(a[i + c]) / ya1 - 1, cs = Double(s[i + c]) / ys1 - 1
                    num[b] += ca * cs; den[b] += ca * ca
                }
            }
        }
        var out = String(format: "%d photos (%d unaligned). log2 Yapple → log2 Yscene, chroma k, n:", Int(straight), Int(flip))
        for b in 0..<bins where curve[b].count > 50 {
            let v = curve[b].sorted()
            out += String(format: "\n  %.1f → %.2f [%.2f %.2f] k %.2f n %d", lo + Float(b) * step, v[v.count / 2],
                          v[v.count / 4], v[v.count * 3 / 4], num[b] / max(den[b], 1e-9), v.count)
        }
        return out
    }

    /// The LibRaw path on its own, for the on-device check (`SPEKTRAFILM_UI_TEST_LIBRAW_CHECK`).
    static func debugLibRaw(data: Data, typeHint: UTType?, maxLongEdge: Int) throws -> DecodedFrame {
        try libRaw(data, hint: typeHint, identifier: typeHint?.identifier, maxLongEdge: maxLongEdge, targetAspect: nil)
    }
}
#endif
