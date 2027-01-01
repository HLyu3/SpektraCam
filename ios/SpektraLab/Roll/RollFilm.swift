//  RollFilm.swift — the film in the camera: a ribbon that comes out of the cassette, crosses the gate, goes over the
//  sprocket and winds onto the take-up spool. Made anew whenever it moves (a few hundred points).

import CoreGraphics
import RealityKit
import simd

/// The way the film lies, seen from above: points (x, z) with the distance along it.
@available(iOS 18.0, *)
struct FilmPath {
    private(set) var points: [SIMD2<Float>] = []
    private(set) var at: [Float] = []
    var length: Float { at.last ?? 0 }

    init(_ p: [SIMD2<Float>]) {
        points = p
        var s: Float = 0
        for k in p.indices { if k > 0 { s += simd_distance(p[k], p[k - 1]) }; at.append(s) }
    }

    /// Threaded: across the gate, over the sprocket's teeth, round the spool `turns` times.
    static func threaded(turns: Float = 3) -> FilmPath {
        let z = RollCamera.filmZ, c = SIMD2<Float>(RollCamera.spoolX, 0)
        var p = stride(from: Float(-37), through: 20, by: 3).map { SIMD2($0, z) }
        p += [SIMD2(23, z - 0.05), SIMD2(25, z - 0.25), SIMD2(27, z - 0.5), SIMD2(29, z - 0.72)]
        let n = Int(turns * 36)
        for k in 0...n {
            let t = Float(k) / 36, a = Float.pi / 2 - t * 2 * .pi - 0.12, r = 7.9 + 0.32 * t
            p.append(c + SIMD2(r * cos(a), r * sin(a)))
        }
        return FilmPath(p)
    }

    /// Loose: out of the cassette, its tip held at `tip`, bowed a little towards you.
    static func loose(to tip: SIMD2<Float>) -> FilmPath {
        let a = SIMD2<Float>(-37, RollCamera.filmZ), reach = max(tip.x - a.x, 1)
        let b = SIMD2(a.x + reach * 0.45, a.y + 0.3), c = SIMD2(tip.x - reach * 0.35, tip.y + reach * 0.05)
        return FilmPath((0...40).map { k in
            let t = Float(k) / 40, u = 1 - t
            return a * (u * u * u) + b * (3 * u * u * t) + c * (3 * u * t * t) + tip * (t * t * t)
        })
    }

    /// The point `s` along, and the way it runs there.
    func place(_ s: Float) -> (SIMD2<Float>, SIMD2<Float>) {
        var k = 1
        while k < at.count - 1, at[k] < s { k += 1 }
        let d = points[k] - points[k - 1], l = max(at[k] - at[k - 1], 1e-5)
        return (points[k - 1] + d * ((s - at[k - 1]) / l), d / l)
    }
}

@available(iOS 18.0, *)
extension RollCamera {
    nonisolated static let filmHeight: Float = 35, leaderLength: Float = 76, frameLength: Float = 38

    /// The strip's looks: a leader with its half-width tongue, then frames with perforations, the back of the film towards you.
    static func filmMaterials(_ base: CGColor) throws -> [PhysicallyBasedMaterial] {
        func perforations(_ e: Engraving, from: CGFloat, to: CGFloat, both: (CGFloat) -> Bool) {
            e.c.setBlendMode(.clear)
            for k in 0..<Int((to - from) / 4.75) {
                let x = from + 2.375 + CGFloat(k) * 4.75 - e.w / 2
                for y in [CGFloat(-14.35), 14.35] where y < 0 || both(x + e.w / 2) {
                    e.c.addPath(CGPath(roundedRect: CGRect(x: x - 0.99, y: y - 1.4, width: 1.98, height: 2.8), cornerWidth: 0.5, cornerHeight: 0.5, transform: nil)); e.c.fillPath()
                }
            }
            e.c.setBlendMode(.normal)
        }
        // Leader: x runs from the tip into the film.
        let lead = Engraving(CGFloat(leaderLength), 35, dots: 14)
        let half = CGFloat(leaderLength) / 2
        lead.c.setFillColor(base)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -half + 5, y: -17.5)); p.addLine(to: CGPoint(x: half, y: -17.5)); p.addLine(to: CGPoint(x: half, y: 17.5))
        p.addLine(to: CGPoint(x: -half + 52, y: 17.5)); p.addQuadCurve(to: CGPoint(x: -half + 44, y: 9), control: CGPoint(x: -half + 46, y: 17))
        p.addQuadCurve(to: CGPoint(x: -half + 36, y: 3.5), control: CGPoint(x: -half + 42, y: 3.5)); p.addLine(to: CGPoint(x: -half + 5, y: 3.5))
        p.addQuadCurve(to: CGPoint(x: -half, y: -2), control: CGPoint(x: -half, y: 3.5)); p.addLine(to: CGPoint(x: -half, y: -12))
        p.addQuadCurve(to: CGPoint(x: -half + 5, y: -17.5), control: CGPoint(x: -half, y: -17.5)); p.closeSubpath()
        lead.c.addPath(p); lead.c.fillPath()
        perforations(lead, from: 0, to: CGFloat(leaderLength)) { $0 > 55 }
        let body = Engraving(CGFloat(frameLength), 35, dots: 14, ground: base)
        perforations(body, from: 0, to: CGFloat(frameLength)) { _ in true }
        return try [lead, body].map { e in
            var m = RollMaterials.plain(grey(1), metal: 0, rough: 0.28)
            let t = e.paint()
            m.baseColor = .init(tint: .white, texture: try RollMaterials.texture(t.colour))
            m.blending = .transparent(opacity: .init(scale: 1, texture: try RollMaterials.texture(t.cover, .raw)))
            m.opacityThreshold = 0.5; m.faceCulling = .none; m.specular = 0.7
            return m
        }
    }

    /// Lays the film along `path` with its tip `reach` mm from the start.
    func lay(_ path: FilmPath, reach: Float) throws {
        let end = min(reach, path.length)
        guard end > 1, let coats = filmCoats else { film.children.removeAll(); return }
        let split = reach - Self.leaderLength                     // where the leader begins, on the path
        var stops = path.at.filter { $0 < end } + [end]
        if split > 0, split < end { stops.append(split) }
        // A frame's texture starts over at each of these.
        var s = split - Self.frameLength
        while s > 0 { if s < end { stops.append(s) }; s -= Self.frameLength }
        stops.sort()
        var parts = [Geo(), Geo()]
        for k in 1..<stops.count where stops[k] - stops[k - 1] > 1e-3 {
            let a = stops[k - 1], b = stops[k], middle = (a + b) / 2, leader = middle > split ? 0 : 1
            let base = UInt32(parts[leader].p.count)
            for q in [a, b] {
                let (p, d) = path.place(q), n = SIMD3(-d.y, 0, d.x), back = reach - q      // from the tip
                let u: Float
                if leader == 0 { u = back / Self.leaderLength } else {
                    let frame = ((reach - middle - Self.leaderLength) / Self.frameLength).rounded(.down)
                    u = (back - Self.leaderLength) / Self.frameLength - frame
                }
                for (y, v) in [(-Self.filmHeight / 2, Float(0)), (Self.filmHeight / 2, Float(1))] {
                    parts[leader].p.append(SIMD3(p.x, Self.gateY + y, p.y)); parts[leader].n.append(n); parts[leader].uv.append(SIMD2(u, v))
                }
            }
            parts[leader].i += [base, base + 2, base + 1, base + 1, base + 2, base + 3]
        }
        for (k, g) in parts.enumerated() {
            let e = film.children.count > k ? film.children[k] as? ModelEntity : nil
            if g.i.isEmpty { e?.isEnabled = false; continue }
            let mesh = try g.mesh()
            if let e { e.isEnabled = true; e.model?.mesh = mesh } else {
                while film.children.count < k { film.addChild(ModelEntity()) }
                film.addChild(ModelEntity(mesh: mesh, materials: [coats[k]]))
            }
        }
    }
}
