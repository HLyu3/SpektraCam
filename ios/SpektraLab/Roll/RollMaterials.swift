//  RollMaterials.swift — what the film camera's parts are made of: textures worked out in code (leather grain, blasted
//  chrome, engraved numbers), and the studio the metal reflects.

import CoreGraphics
import CoreText
import Foundation
import Metal
import RealityKit

/// A square of heights that repeats, for grain and bumps.
struct Relief {
    let size: Int
    var h: [Float]

    /// Pebbled leather: cells round scattered points, each a soft dome.
    static func leather(_ size: Int = 512, cells: Int = 22, seed: UInt64 = 7) -> Relief {
        var rng = Seeded(seed), points: [SIMD2<Float>] = []
        for y in 0..<cells { for x in 0..<cells { points.append(SIMD2(Float(x) + .random(in: 0.1...0.9, using: &rng), Float(y) + .random(in: 0.1...0.9, using: &rng))) } }
        var h = [Float](repeating: 0, count: size * size)
        h.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: size) { y in
                for x in 0..<size {
                    let q = SIMD2(Float(x), Float(y)) / Float(size) * Float(cells)
                    let cx = Int(q.x), cy = Int(q.y)
                    var near: Float = 9, next: Float = 9
                    for j in -1...1 { for i in -1...1 {
                        let gx = (cx + i + cells) % cells, gy = (cy + j + cells) % cells
                        let at = points[gy * cells + gx] + SIMD2(Float(cx + i - gx), Float(cy + j - gy))
                        let d = simd_distance(at, q)
                        if d < near { next = near; near = d } else if d < next { next = d }
                    } }
                    let edge = min((next - near) * 2.2, 1)          // 0 in the creases between two pebbles
                    out[y * size + x] = (edge * edge * (3 - 2 * edge)) * (1 - near * near * 0.35)
                }
            }
        }
        return Relief(size: size, h: h)
    }

    /// Fine even noise, softened: blasted metal, matt paint.
    static func grain(_ size: Int = 256, soften: Int = 1, seed: UInt64 = 3) -> Relief {
        var rng = Seeded(seed)
        var h = (0..<size * size).map { _ in Float.random(in: 0...1, using: &rng) }
        for _ in 0..<soften {
            h = h.indices.map { k in
                let x = k % size, y = k / size, r = (x + 1) % size, l = (x + size - 1) % size, d = (y + 1) % size, u = (y + size - 1) % size
                return (h[k] * 2 + h[y * size + r] + h[y * size + l] + h[d * size + x] + h[u * size + x]) / 6
            }
        }
        return Relief(size: size, h: h)
    }

    func normals(_ strength: Float) -> CGImage {
        var px = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size { for x in 0..<size {
            let dx = h[y * size + (x + 1) % size] - h[y * size + (x + size - 1) % size]
            let dy = h[((y + 1) % size) * size + x] - h[((y + size - 1) % size) * size + x]
            let v = simd_normalize(SIMD3(-dx * strength, dy * strength, 1)) * 0.5 + 0.5, o = (y * size + x) * 4
            px[o] = UInt8(v.x * 255); px[o + 1] = UInt8(v.y * 255); px[o + 2] = UInt8(v.z * 255)
        } }
        return Self.image(px, size, size)
    }

    /// Heights as grey, from `low` (0) to `high` (1).
    func grey(_ low: Float, _ high: Float) -> CGImage {
        var px = [UInt8](repeating: 255, count: size * size * 4)
        for k in h.indices { let v = UInt8(min(max(low + (high - low) * h[k], 0), 1) * 255); px[k * 4] = v; px[k * 4 + 1] = v; px[k * 4 + 2] = v }
        return Self.image(px, size, size)
    }

    static func image(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage {
        CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(px) as CFData)!,
                decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}

/// The same numbers every time: the camera looks the same at every launch.
struct Seeded: RandomNumberGenerator {
    private var s: UInt64
    init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s &* 2685821657736338717 }
}

/// Drawing on a texture: millimetres, the origin in the middle, y up.
struct Engraving {
    let c: CGContext
    let w: CGFloat, h: CGFloat

    init(_ w: CGFloat, _ h: CGFloat, dots: CGFloat = 28, ground: CGColor? = nil) {
        self.w = w; self.h = h
        c = CGContext(data: nil, width: Int(w * dots), height: Int(h * dots), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: dots, y: dots); c.translateBy(x: w / 2, y: h / 2)
        if let ground { c.setFillColor(ground); c.fill(CGRect(x: -w / 2, y: -h / 2, width: w, height: h)) }
    }

    /// Words with their middle at (x, y), `size` mm tall capitals, turned `turn` degrees.
    func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: CGColor, turn: CGFloat = 0, font: String = "DINAlternate-Bold", spread: CGFloat = 0) {
        let f = CTFontCreateWithName(font as CFString, size / 0.7, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): f, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): spread]))
        let b = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        c.saveGState()
        c.translateBy(x: x, y: y); c.rotate(by: turn * .pi / 180)
        c.textPosition = CGPoint(x: -(b.width - spread) / 2, y: -size / 2)
        CTLineDraw(line, c)
        c.restoreGState()
    }

    func image() -> CGImage { c.makeImage()! }

    /// Colour and coverage apart: RealityKit takes a texture's opacity from its red channel. Bare ground gets the paint's
    /// mean colour, or the smaller mipmaps would darken every edge.
    func paint() -> (colour: CGImage, cover: CGImage) {
        let n = c.width * c.height, row = c.bytesPerRow, d = c.data!.bindMemory(to: UInt8.self, capacity: row * c.height)
        var colour = [UInt8](repeating: 255, count: n * 4), cover = colour, sum = SIMD3<Int>.zero, count = 0
        for y in 0..<c.height { for x in 0..<c.width {
            let o = y * row + x * 4, a = Int(d[o + 3])
            guard a > 0 else { continue }
            let v = SIMD3(Int(d[o]), Int(d[o + 1]), Int(d[o + 2])) &* 255 / SIMD3(repeating: a)
            sum = sum &+ v; count += 1
            let q = (y * c.width + x) * 4
            for k in 0..<3 { colour[q + k] = UInt8(min(v[k], 255)) }
        } }
        let mean = sum / SIMD3(repeating: max(count, 1))
        for y in 0..<c.height { for x in 0..<c.width {
            let a = d[y * row + x * 4 + 3], q = (y * c.width + x) * 4
            for k in 0..<3 { cover[q + k] = a; if a == 0 { colour[q + k] = UInt8(mean[k]) } }
        } }
        return (Relief.image(colour, c.width, c.height), Relief.image(cover, c.width, c.height))
    }
}

func grey(_ v: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: v, green: v, blue: v, alpha: a) }
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }

/// UIColor on the phone, NSColor in the Mac rig.
func tint(_ c: CGColor) -> PhysicallyBasedMaterial.Color { let k = c.components!; return .init(red: k[0], green: k[1], blue: k[2], alpha: k[3]) }

@available(iOS 18.0, *)
@MainActor
struct RollMaterials {
    typealias PBM = PhysicallyBasedMaterial
    let chrome, polished, brushed, leather, black, blackMetal, steel, cloth, glass, clear, violet, amber, void, felt: PBM

    static func texture(_ image: CGImage, _ kind: TextureResource.Semantic = .color) throws -> PBM.Texture {
        var o = TextureResource.CreateOptions(semantic: kind); o.mipmapsMode = .allocateAndGenerateAll
        let t = try TextureResource(image: image, options: o)
        let s = MTLSamplerDescriptor()
        s.sAddressMode = .repeat; s.tAddressMode = .repeat
        s.minFilter = .linear; s.magFilter = .linear; s.mipFilter = .linear; s.maxAnisotropy = 8
        return PBM.Texture(t, sampler: .init(s))
    }

    static func plain(_ c: CGColor, metal: Float, rough: Float, coat: Float = 0) -> PBM {
        var m = PBM()
        m.baseColor = .init(tint: tint(c)); m.metallic = .init(floatLiteral: metal); m.roughness = .init(floatLiteral: rough)
        if coat > 0 { m.clearcoat = .init(floatLiteral: coat); m.clearcoatRoughness = .init(floatLiteral: 0.04) }
        return m
    }

    /// Paint in the shape of what was drawn, laid on a surface. No shine of its own: the bare parts would show it.
    static func paint(_ e: Engraving) throws -> PBM {
        var m = plain(grey(1), metal: 0, rough: 1)
        let p = e.paint()
        m.baseColor = .init(tint: .white, texture: try texture(p.colour)); m.specular = 0.0
        m.blending = .transparent(opacity: .init(scale: 1, texture: try texture(p.cover, .raw)))
        return m
    }

    /// A soft dark spot: what a part keeps from the light on the surface under it.
    static func shade(_ strength: CGFloat, core: CGFloat = 0.5) throws -> PBM {
        let e = Engraving(10, 10, dots: 12.8)
        let g = CGGradient(colorsSpace: nil, colors: [grey(0, strength), grey(0, strength), grey(0, strength * 0.35), grey(0, 0)] as CFArray, locations: [0, core, (1 + core) / 2, 1])!
        e.c.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 5, options: [])
        var m = try paint(e); m.writesDepth = false                              // or one shade cuts a hole into the next
        return m
    }

    /// How much of a shade is left. (An `OpacityComponent` would write depth.)
    static func fade(_ e: ModelEntity, to k: Float) {
        guard var m = e.model?.materials.first as? PBM, case .transparent(let o) = m.blending, abs(o.scale - k) > 0.004 else { return }
        m.blending = .transparent(opacity: .init(scale: k, texture: o.texture)); e.model?.materials = [m]
    }

    init() throws {
        let fine = Relief.grain(256, soften: 1), soft = Relief.grain(256, soften: 3, seed: 5), pebble = Relief.leather()
        let fineN = try Self.texture(fine.normals(0.22), .normal), softN = try Self.texture(soft.normals(1.4), .normal)
        var m = Self.plain(rgb(0.83, 0.825, 0.81), metal: 1, rough: 1)          // satin chrome: blasted, then plated
        m.roughness = .init(scale: 1, texture: try Self.texture(fine.grey(0.30, 0.42), .raw)); m.normal = .init(texture: fineN)
        chrome = m
        polished = Self.plain(rgb(0.88, 0.875, 0.86), metal: 1, rough: 0.12)
        m = Self.plain(rgb(0.80, 0.80, 0.79), metal: 1, rough: 0.32)
        m.anisotropyLevel = .init(floatLiteral: 0.7); brushed = m
        m = Self.plain(grey(0.1), metal: 0, rough: 1)
        m.baseColor = .init(tint: tint(rgb(0.15, 0.145, 0.142)), texture: try Self.texture(pebble.grey(0.3, 1)))
        m.roughness = .init(scale: 1, texture: try Self.texture(pebble.grey(0.8, 0.42), .raw)); m.normal = .init(texture: try Self.texture(pebble.normals(4.2), .normal))
        leather = m
        m = Self.plain(rgb(0.085, 0.085, 0.088), metal: 0, rough: 0.66); m.normal = .init(texture: softN); black = m
        m = Self.plain(rgb(0.10, 0.10, 0.104), metal: 0, rough: 0.36); m.normal = .init(texture: fineN); blackMetal = m
        steel = Self.plain(rgb(0.68, 0.675, 0.67), metal: 1, rough: 0.24)
        m = Self.plain(rgb(0.085, 0.085, 0.09), metal: 0, rough: 0.9); m.normal = .init(texture: softN); cloth = m
        glass = Self.plain(rgb(0.012, 0.014, 0.022), metal: 0, rough: 0.03, coat: 1)
        m = Self.plain(grey(0), metal: 0, rough: 0.02); m.blending = .transparent(opacity: .init(scale: 0.12)); clear = m
        m = Self.plain(rgb(0.30, 0.13, 0.42), metal: 1, rough: 0.03); m.blending = .transparent(opacity: .init(scale: 0.42)); violet = m
        m = Self.plain(rgb(0.50, 0.30, 0.10), metal: 1, rough: 0.03); m.blending = .transparent(opacity: .init(scale: 0.42)); amber = m
        void = Self.plain(grey(0), metal: 0, rough: 1)
        m = Self.plain(rgb(0.13, 0.125, 0.12), metal: 0, rough: 0.95); m.specular = 0.25
        m.normal = .init(texture: try Self.texture(Relief.grain(256, soften: 2, seed: 11).normals(2.4), .normal)); felt = m
    }

    private struct Box { let at, right, up: SIMD3<Float>; let color: SIMD3<Float>; let soft: Float }

    /// The darkroom's lamp: one soft box over the bench, all of its colour, and next to nothing round it.
    static func safelight(_ c: CGColor) async throws -> EnvironmentResource {
        let k = c.components!.map { Float($0) }, tint = SIMD3(k[0] * k[0], k[1] * k[1], k[2] * k[2])
        return try await room(256, 128, ground: tint * 0.05, sky: tint * 0.12, below: tint * 0.01, [
            Box(at: SIMD3(-0.4, 2.2, -1.1), right: SIMD3(0.9, 0, 0), up: SIMD3(0, 0.2, 0.5), color: tint * 5, soft: 0.8),
            Box(at: SIMD3(2.4, 1.0, 0.8), right: SIMD3(0, 0, 0.6), up: SIMD3(0, 0.7, 0), color: tint * 0.9, soft: 0.9)])
    }

    /// The studio, as light coming from soft boxes round a dark room (the viewer stands at +z).
    static func studio() async throws -> EnvironmentResource {
        try await room(1024, 512, ground: SIMD3(0.10, 0.095, 0.092), sky: SIMD3(0.24, 0.24, 0.25), below: SIMD3(0.035, 0.03, 0.027), [
            Box(at: SIMD3(-0.2, 2.4, -0.9), right: SIMD3(1.5, 0, 0), up: SIMD3(0, 0.25, 0.75), color: SIMD3(2.9, 2.87, 2.8), soft: 0.9),   // overhead
            Box(at: SIMD3(-0.9, 1.35, 2.6), right: SIMD3(1.3, 0, 0.35), up: SIMD3(0, 0.75, 0), color: SIMD3(2.5, 2.42, 2.3), soft: 0.5),   // over your shoulder
            Box(at: SIMD3(-2.6, 0.55, 0.5), right: SIMD3(0, 0, 0.26), up: SIMD3(0, 1.3, 0), color: SIMD3(6.0, 6.2, 6.6), soft: 0.35),      // strip, left
            Box(at: SIMD3(2.6, 0.65, -0.3), right: SIMD3(0, 0, 0.34), up: SIMD3(0, 0.9, 0), color: SIMD3(6.4, 4.9, 3.3), soft: 0.4),       // lamp, right
            Box(at: SIMD3(0.5, 1.0, -2.7), right: SIMD3(1.6, 0, 0), up: SIMD3(0, 0.55, 0), color: SIMD3(1.5, 1.6, 1.8), soft: 0.5)])       // window, far side
    }

    private static func room(_ w: Int, _ h: Int, ground: SIMD3<Float>, sky: SIMD3<Float>, below: SIMD3<Float>, _ boxes: [Box]) async throws -> EnvironmentResource {
        var px = [Float](repeating: 1, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let a = (Float(x) + 0.5) / Float(w) * 2 * .pi, t = (Float(y) + 0.5) / Float(h) * .pi
            let d = SIMD3(-sin(a) * sin(t), cos(t), cos(a) * sin(t))
            var c = simd_mix(ground, sky, SIMD3(repeating: max(d.y, 0)))
            if d.y < 0 { c = simd_mix(ground, below, SIMD3(repeating: min(-d.y * 3, 1))) }     // the table
            for b in boxes {
                let n = simd_normalize(simd_cross(b.right, b.up)), along = simd_dot(d, n)
                guard abs(along) > 1e-4 else { continue }
                let k = simd_dot(b.at, n) / along
                guard k > 0 else { continue }
                let q = d * k - b.at, u = abs(simd_dot(q, b.right) / simd_length_squared(b.right)), v = simd_dot(q, b.up) / simd_length_squared(b.up)
                let e = min(max((1 - u) / b.soft, 0), 1) * min(max((1 - abs(v)) / b.soft, 0), 1)
                c += b.color * (e * e * (3 - 2 * e)) * (1 + 0.25 * v)
            }
            let o = (y * w + x) * 4
            px[o] = c.x; px[o + 1] = c.y; px[o + 2] = c.z
        } }
        let data = px.withUnsafeBufferPointer { Data(buffer: $0) }
        let image = CGImage(width: w, height: h, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: w * 16, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                            provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return try await EnvironmentResource(equirectangular: image)
    }
}
