//  SkyMask.swift — 局部 › 天空: where the sky is, without a model (Vision finds subjects and people, not skies).
//
//  On a small 8-bit copy of the picture: a pixel can be sky when it is bright enough and not warmer than it is blue
//  (blue sky, white or grey overcast, not foliage, skin, brick or sunset-lit walls); the sky is what of those is
//  reached from the top edge without crossing a hard edge (a step in brightness), so a white wall below the horizon,
//  not touching the top through sky, stays out. Then softened by a few pixels so the edge of a tree line feathers.
//  shortcut: a clear rule, not segmentation — a sunset sky (warm) or a sky seen only through leaves is missed; a
//  machine-learning model would be the upgrade.

import Foundation

enum SkyMask {
    /// `rgba`: `width × height` 8-bit RGBA (sRGB, top row first). The mask, 0…1, one value a pixel.
    static func find(rgba: [UInt8], width w: Int, height h: Int) -> [Float] {
        let n = w * h
        guard n > 0, rgba.count >= n * 4 else { return [] }
        var y = [Float](repeating: 0, count: n)
        var can = [Bool](repeating: false, count: n)
        for i in 0..<n {
            let r = Float(rgba[4 * i]) / 255, g = Float(rgba[4 * i + 1]) / 255, b = Float(rgba[4 * i + 2]) / 255
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            y[i] = l
            let warm = r - b                     // > 0: warmer than blue
            let green = g - max(r, b)            // foliage
            can[i] = l > 0.3 && warm < 0.06 && green < 0.05
        }
        // Flood from the top row through sky-able pixels, stopping at a brightness step.
        var sky = [Bool](repeating: false, count: n)
        var stack: [Int] = []
        for x in 0..<w where can[x] { sky[x] = true; stack.append(x) }
        let step: Float = 0.06
        while let i = stack.popLast() {
            let px = i % w, py = i / w
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = px + dx, ny = py + dy
                guard nx >= 0, nx < w, ny >= 0, ny < h else { continue }
                let j = ny * w + nx
                if !sky[j], can[j], abs(y[j] - y[i]) < step { sky[j] = true; stack.append(j) }
            }
        }
        // Soften: a box blur twice (≈ a Gaussian), radius ~1 % of the long edge.
        var m = sky.map { $0 ? Float(1) : 0 }
        let r = max(1, max(w, h) / 100)
        for _ in 0..<2 { m = boxBlur(m, w, h, r) }
        return m
    }

    private static func boxBlur(_ v: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        var a = [Float](repeating: 0, count: v.count), out = [Float](repeating: 0, count: v.count)
        for yy in 0..<h {
            var s: Float = 0
            for x in -r...r { s += v[yy * w + min(max(x, 0), w - 1)] }
            for x in 0..<w {
                a[yy * w + x] = s / Float(2 * r + 1)
                s += v[yy * w + min(x + r + 1, w - 1)] - v[yy * w + max(x - r, 0)]
            }
        }
        for x in 0..<w {
            var s: Float = 0
            for yy in -r...r { s += a[min(max(yy, 0), h - 1) * w + x] }
            for yy in 0..<h {
                out[yy * w + x] = s / Float(2 * r + 1)
                s += a[min(yy + r + 1, h - 1) * w + x] - a[max(yy - r, 0) * w + x]
            }
        }
        return out
    }
}
