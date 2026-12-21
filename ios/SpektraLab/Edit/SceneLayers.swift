//  SceneLayers.swift — 局部 › 在底片上: a layer's exposure given to the scene BEFORE the film, as dodging and burning in
//  the camera would (upstream 2.5.0's scene layers, RFC-052). The film then develops it: a sky held back a stop keeps its
//  grain and the film's own roll-off instead of a print darkened afterwards.
//
//  Upstream hands the engine mask planes (`spk_set_scene_layers`, a gain on the cone responses); with exposure only that
//  gain is a scalar 2^(k·e), so here it is multiplied straight into the decoded scene-linear frame — the same light, no
//  engine change — and a change re-decodes the frame (`respond`).
//  The mask is evaluated on the CPU with the GPU blend's formulas (`LocalAdjust.swift`'s `maskAt`), in fractions of the
//  frame handed to the engine.
//  shortcut: subject / person parts count as empty here (Vision runs on the finished picture), luminance reads the
//  scene (Rec. 709 luma of the linear frame, gamma 2.2) not the print, and with the film edge on the mask is laid on
//  the picture inside the rebate (the canvas shows the rebate too, so handles sit a little off). Upgrade: hand the
//  engine real planes once the iOS session takes them.

import CoreGraphics
import Foundation

extension DecodedFrame {
    /// The frame with each layer's exposure (stops × its mask) multiplied in. In place, as `balanced`.
    nonisolated func exposedLocally(_ layers: [LocalAdjustment]) -> DecodedFrame {
        guard !layers.isEmpty, width > 0, height > 0 else { return self }
        let (w, h) = (width, height)
        // Textured parts at a small size, sampled nearest.
        let long = max(w, h), small = min(1, 1024 / Double(long))
        let tw = max(1, Int(Double(w) * small)), th = max(1, Int(Double(h) * small))
        var textures: [String: [Float]] = [:]
        for l in layers {
            for (i, q) in l.mask.enumerated() {
                switch q.kind {
                case .brush:
                    textures["\(l.id)-\(i)"] = BrushMasks.raster(q.strokes, width: tw, height: th).map { Float($0) / 255 }
                case .sky:
                    if textures["sky"] == nil { textures["sky"] = SkyMask.find(rgba: encodedRGBA(width: tw, height: th), width: tw, height: th) }
                default: break
                }
            }
        }
        nonisolated(unsafe) let tex = textures
        pixels.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            nonisolated(unsafe) let p = UnsafeMutablePointer(mutating: base)
            DispatchQueue.concurrentPerform(iterations: h) { y in
                let fy = (Double(y) + 0.5) / Double(h)
                let ty = min(th - 1, Int(fy * Double(th)))
                var q = p + y * w * 3
                for x in 0..<w {
                    let fx = (Double(x) + 0.5) / Double(w)
                    let tx = min(tw - 1, Int(fx * Double(tw)))
                    let luma = pow(max(0, 0.2126 * Double(q[0]) + 0.7152 * Double(q[1]) + 0.0722 * Double(q[2])), 1 / 2.2)
                    var stops = 0.0
                    for l in layers {
                        var m = 0.0
                        for (i, part) in l.mask.enumerated() {
                            var c: Double
                            switch part.kind {
                            case .linear:
                                let dx = part.x1 - part.x0, dy = part.y1 - part.y0
                                let t = ((fx - part.x0) * dx + (fy - part.y0) * dy) / max(dx * dx + dy * dy, 1e-6)
                                c = 1 - SceneMask.smoothstep(0, 1, t)
                            case .radial:
                                let rx = (fx - part.cx) / max(part.rx, 1e-4), ry = (fy - part.cy) / max(part.ry, 1e-4)
                                let f = min(max(part.feather, 0.01), 1)
                                c = 1 - SceneMask.smoothstep(1 - f, 1, (rx * rx + ry * ry).squareRoot())
                            case .luminance:
                                let soft = max(part.lumSoft, 0.001)
                                let below = part.lumLow <= 0 ? 1 : SceneMask.smoothstep(part.lumLow - soft, part.lumLow, luma)
                                let above = part.lumHigh >= 1 ? 1 : 1 - SceneMask.smoothstep(part.lumHigh, part.lumHigh + soft, luma)
                                c = below * above
                            case .brush:
                                c = Double(tex["\(l.id)-\(i)"]?[ty * tw + tx] ?? 0)
                            case .sky:
                                c = Double(tex["sky"]?[ty * tw + tx] ?? 0)
                            case .subject, .person:
                                c = 0
                            }
                            if part.inverted { c = 1 - c }
                            m = i == 0 ? c : MaskPart.join(m, c, part.combine)
                        }
                        stops += m * l.exposure
                    }
                    if stops != 0 {
                        let g = Float(pow(2, stops))
                        q[0] *= g; q[1] *= g; q[2] *= g
                    }
                    q += 3
                }
            }
        }
        return self
    }

    /// A small 8-bit gamma-encoded RGBA copy (nearest pixel), for the sky finder.
    nonisolated private func encodedRGBA(width tw: Int, height th: Int) -> [UInt8] {
        var out = [UInt8](repeating: 255, count: tw * th * 4)
        pixels.withUnsafeBufferPointer { p in
            for y in 0..<th {
                let sy = min(height - 1, Int((Double(y) + 0.5) / Double(th) * Double(height)))
                for x in 0..<tw {
                    let sx = min(width - 1, Int((Double(x) + 0.5) / Double(tw) * Double(width)))
                    for c in 0..<3 {
                        let v = pow(Double(min(max(p[(sy * width + sx) * 3 + c], 0), 1)), 1 / 2.2)
                        out[(y * tw + x) * 4 + c] = UInt8(v * 255)
                    }
                }
            }
        }
        return out
    }
}

enum SceneMask {
    @inline(__always) static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
