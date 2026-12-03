//  ViewfinderCalibration.swift — the film viewfinder's input: the camera's video frame is Apple's finished picture
//  (darker shadows, rolled-off highlights, more colour), while a shot develops from the flatter ProRAW. Without
//  this the film's look went on top of Apple's and the viewfinder showed far richer colour than the print (the
//  owner, 2026-12-03). Undone here, to first order, before the chart reaches the engine.
//
//  Measured on the 17 Pro Max (2026-12-03, DEBUG hook SPEKTRAFILM_UI_TEST_VF_SHOT: the video frame at the shutter
//  against the ProRAW shot, both linear ProPhoto, levels matched at 18 % grey): scene chroma ≈ 0.75 × the video's
//  across the mid-tones; the video's shadows sit up to ~2 stops lower; its highlights are compressed.
//  shortcut: one indoor scene, one phone; re-measure with the hook if a viewfinder still disagrees with its prints.

import Foundation

enum ViewfinderCalibration {
    /// Chroma of the scene against the video's, about its luminance, lower in the shadows: (log2 video luminance, chroma), linear between, flat beyond. A second room (floor, bed;
    /// 2026-12-03) measured 0.65–0.70 in the mid-tones, 0.4–0.6 below −4.5; the first 0.75–0.8 — the lower kept, as
    /// the owner still saw the floor richer in the viewfinder than in the print.
    static let chromaByTone: [(video: Float, chroma: Float)] = [(-6, 0.4), (-5, 0.48), (-4, 0.6), (-3, 0.66), (-2, 0.68)]

    static func chroma(atLog2 y: Float) -> Float {
        guard let first = chromaByTone.first, let last = chromaByTone.last else { return 0.7 }
        if y <= first.video { return first.chroma }
        if y >= last.video { return last.chroma }
        for (a, b) in zip(chromaByTone, chromaByTone.dropFirst()) where y <= b.video {
            return a.chroma + (y - a.video) / (b.video - a.video) * (b.chroma - a.chroma)
        }
        return last.chroma
    }

    /// log2 luminance of the video frame (linear) → of the scene, anchored at 18 % grey (−2.47). Linear in between,
    /// slope 1 beyond the ends.
    static let tone: [(video: Float, scene: Float)] = [
        (-8, -5.5), (-7, -5.0), (-6, -4.44), (-5, -4.01), (-4, -3.50), (-3, -2.92), (-2.47, -2.47),
        (-2, -2.05), (-1.5, -1.55), (-1, -0.95), (-0.5, -0.3), (0, 0.4),
    ]

    /// Linear sRGB → linear ProPhoto RGB (D65 → D50, Bradford).
    static let toProPhoto: [[Float]] = [[0.52935, 0.33007, 0.14058], [0.09837, 0.87346, 0.02816], [0.01688, 0.11767, 0.86544]]

    static func sceneLog2(_ y: Float) -> Float {
        guard let first = tone.first, let last = tone.last else { return y }
        if y <= first.video { return first.scene + (y - first.video) }
        if y >= last.video { return last.scene + (y - last.video) }
        for (a, b) in zip(tone, tone.dropFirst()) where y <= b.video {
            return a.scene + (y - a.video) / (b.video - a.video) * (b.scene - a.scene)
        }
        return y
    }

    /// One viewfinder colour (sRGB, encoded 0…1) → the scene it stands for, linear ProPhoto RGB.
    static func scene(_ encoded: (Float, Float, Float)) -> (Float, Float, Float) {
        func decode(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let s = [decode(encoded.0), decode(encoded.1), decode(encoded.2)]
        let p = toProPhoto.map { $0[0] * s[0] + $0[1] * s[1] + $0[2] * s[2] }
        let y = 0.288 * p[0] + 0.712 * p[1]
        guard y > 1e-7 else { return (0, 0, 0) }
        let ys = exp2(sceneLog2(log2(y))), k = chroma(atLog2: log2(y))
        let out = p.map { max(0, ys * (1 + k * ($0 / y - 1))) }
        return (out[0], out[1], out[2])
    }

    // MARK: metering — the viewfinder exposed as the develop will meter the shot

    /// log2 scene luminance of a grey video pixel at encoded luma 0…255.
    static let sceneLog2ByLuma: [Float] = (0..<256).map { l in
        let v = max(Float(l), 0.5) / 255
        let linear = v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        return sceneLog2(log2(linear))
    }

    /// The exposure (EV) the engine's meter would give this scene, from a 256-bin luma histogram of the video:
    /// the engine's own formulas (`exposure_evs_from` in engine/src/pipeline/pipeline.cpp — mean log of P1…P99 to
    /// 0.184; 保高光 / 保阴影 are bounds on it from P99.5 / P5). 中央 is taken as 均衡 (no positions here). Nil when the
    /// develop does not meter (相机, 手动) or there is nothing to meter.
    static func meterEV(counts: [Int], method: String) -> Float? {
        guard !["camera", "manual"].contains(method), counts.count == 256 else { return nil }
        let n = counts.reduce(0, +)
        guard n > 0 else { return nil }
        func percentile(_ q: Double) -> Int {
            let rank = Int(q * Double(n - 1))
            var seen = 0
            for (l, c) in counts.enumerated() { seen += c; if seen > rank { return l } }
            return 255
        }
        let p1 = percentile(0.01), p5 = percentile(0.05), p99 = percentile(0.99), p995 = percentile(0.995)
        var sum: Float = 0, count = 0
        for l in p1...p99 { sum += Float(counts[l]) * sceneLog2ByLuma[l]; count += counts[l] }
        let mid = log2(Float(0.184))
        let balanced = mid - sum / Float(max(count, 1))
        switch method {
        case "protect_highlights": return min(max(mid + 2.5 - sceneLog2ByLuma[p995], balanced - 3), balanced)
        case "protect_shadows": return min(max(mid - 3.5 - sceneLog2ByLuma[p5], balanced), balanced + 2)
        default: return balanced
        }
    }
}
