//  Geo.swift — the shapes the film camera is made of: outlines pushed up into plates with rounded edges, profiles turned
//  on a lathe, flat labels. Millimetres; y is up. Plain arrays, turned into a mesh at the end.

import RealityKit
import simd

struct Geo {
    var p: [SIMD3<Float>] = []
    var n: [SIMD3<Float>] = []
    var uv: [SIMD2<Float>] = []
    var i: [UInt32] = []

    static func + (a: Geo, b: Geo) -> Geo { var g = a; g.add(b); return g }

    mutating func add(_ g: Geo) {
        let base = UInt32(p.count)
        p += g.p; n += g.n; uv += g.uv
        i += g.i.map { $0 + base }
    }

    func moved(_ x: Float, _ y: Float, _ z: Float) -> Geo { var g = self; g.p = p.map { $0 + SIMD3(x, y, z) }; return g }

    func turned(_ degrees: Float, about axis: SIMD3<Float>) -> Geo {
        let q = simd_quatf(angle: degrees * .pi / 180, axis: axis)
        var g = self
        g.p = p.map { q.act($0) }; g.n = n.map { q.act($0) }
        return g
    }

    /// `uv` in units of `mm` millimetres: a texture that repeats every so many.
    func tiled(_ mm: Float) -> Geo { var g = self; g.uv = uv.map { $0 / mm }; return g }

    /// The triangles `keep` says yes to (by their middle and normal): one body, several coats.
    func part(_ keep: (SIMD3<Float>, SIMD3<Float>) -> Bool) -> Geo {
        var g = self; g.i = []
        for t in stride(from: 0, to: i.count, by: 3) {
            let a = Int(i[t]), b = Int(i[t + 1]), c = Int(i[t + 2])
            if keep((p[a] + p[b] + p[c]) / 3, simd_normalize(n[a] + n[b] + n[c])) { g.i += i[t..<t + 3] }
        }
        return g
    }

    @MainActor func mesh() throws -> MeshResource {
        var d = MeshDescriptor()
        d.positions = MeshBuffer(p); d.normals = MeshBuffer(n); d.textureCoordinates = MeshBuffer(uv)
        d.primitives = .triangles(i)
        return try MeshResource.generate(from: [d])
    }

    // MARK: outlines (x, z; clockwise seen from above, so that the outside is on the left)

    /// Corner normals of a closed outline: one a side, joined where the corner is softer than `crease` degrees.
    private static func sides(_ o: [SIMD2<Float>], crease: Float) -> (edge: [SIMD2<Float>], start: [SIMD2<Float>], end: [SIMD2<Float>], miter: [SIMD2<Float>]) {
        let c = o.count, limit = cos(crease * .pi / 180)
        let edge = (0..<c).map { k -> SIMD2<Float> in
            let d = simd_normalize(o[(k + 1) % c] - o[k])
            return SIMD2(d.y, -d.x)
        }
        var start = edge, end = edge, miter = edge
        for k in 0..<c {
            let a = edge[(k + c - 1) % c], b = edge[k], dot = simd_dot(a, b)
            miter[k] = (a + b) / max(1 + dot, 0.2)
            if dot > limit { let m = simd_normalize(a + b); end[(k + c - 1) % c] = m; start[k] = m }
        }
        return (edge, start, end, miter)
    }

    /// The outline from y0 up to y1, its upper and lower edges rounded.
    static func plate(_ outline: [SIMD2<Float>], _ y0: Float, _ y1: Float, top: Float = 0, bottom: Float = 0, crease: Float = 35,
                      caps: Bool = true, steps: Int = 4) -> Geo {
        var area: Float = 0
        for k in outline.indices { let a = outline[k], b = outline[(k + 1) % outline.count]; area += a.x * b.y - b.x * a.y }
        let o = area > 0 ? outline : outline.reversed()
        let s = sides(o, crease: crease), c = o.count
        var rings: [(inset: Float, y: Float, up: Float)] = []        // `up`: how far the normal leans from the side to the cap
        if bottom > 0 { for k in 0...steps { let t = Float(k) / Float(steps) * .pi / 2; rings.append((bottom * (1 - sin(t)), y0 + bottom * (1 - cos(t)), -cos(t))) } }
        else { rings.append((0, y0, 0)) }
        if top > 0 { for k in 0...steps { let t = Float(k) / Float(steps) * .pi / 2; rings.append((top * (1 - cos(t)), y1 - top + top * sin(t), sin(t))) } }
        else { rings.append((0, y1, 0)) }
        var g = Geo()
        var along: Float = 0
        for k in 0..<c {
            let l = (k + 1) % c, length = simd_distance(o[k], o[l]), base = UInt32(g.p.count)
            for r in rings {
                let side = (1 - r.up * r.up).squareRoot()
                for (at, normal, u) in [(k, s.start[k], along), (l, s.end[k], along + length)] {
                    let q = o[at] - s.miter[at] * r.inset
                    g.p.append(SIMD3(q.x, r.y, q.y))
                    g.n.append(simd_normalize(SIMD3(normal.x * side, r.up, normal.y * side)))
                    g.uv.append(SIMD2(u, r.y))
                }
            }
            for r in 0..<UInt32(rings.count - 1) {
                let a = base + r * 2
                g.i += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
            }
            along += length
        }
        guard caps else { return g }
        for (inset, y, up) in [(top, y1, Float(1)), (bottom, y0, Float(-1))] {
            let q = o.indices.map { o[$0] - s.miter[$0] * inset }, base = UInt32(g.p.count)
            for v in q { g.p.append(SIMD3(v.x, y, v.y)); g.n.append(SIMD3(0, up, 0)); g.uv.append(SIMD2(v.x, -v.y)) }
            for t in triangles(q) { g.i += up > 0 ? [base + t.0, base + t.2, base + t.1] : [base + t.0, base + t.1, base + t.2] }
        }
        return g
    }

    /// Ear clipping, for outlines of a few hundred points.
    private static func triangles(_ q: [SIMD2<Float>]) -> [(UInt32, UInt32, UInt32)] {
        func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        var left = Array(q.indices), out: [(UInt32, UInt32, UInt32)] = [], k = 0, tried = 0
        while left.count > 3, tried < left.count {
            let a = left[(k + left.count - 1) % left.count], b = left[k % left.count], c = left[(k + 1) % left.count]
            let ear = cross(q[a], q[b], q[c]) > 1e-7 && !left.contains { v in
                v != a && v != b && v != c && cross(q[a], q[b], q[v]) >= 0 && cross(q[b], q[c], q[v]) >= 0 && cross(q[c], q[a], q[v]) >= 0
            }
            if ear { out.append((UInt32(a), UInt32(b), UInt32(c))); left.remove(at: k % left.count); tried = 0 } else { k += 1; tried += 1 }
            k %= max(left.count, 1)
        }
        if left.count == 3 { out.append((UInt32(left[0]), UInt32(left[1]), UInt32(left[2]))) }
        return out
    }

    static func rounded(_ w: Float, _ d: Float, _ r: Float, x: Float = 0, z: Float = 0, steps: Int = 10) -> [SIMD2<Float>] {
        let r = min(r, min(w, d) / 2)
        return [(w / 2 - r, d / 2 - r, 0), (-w / 2 + r, d / 2 - r, 90), (-w / 2 + r, -d / 2 + r, 180), (w / 2 - r, -d / 2 + r, 270)]
            .flatMap { (cx, cz, from) -> [SIMD2<Float>] in
                (0...steps).map { k in
                    let t = (Float(from) + 90 * Float(k) / Float(steps)) * .pi / 180
                    return SIMD2(x + Float(cx) + r * cos(t), z + Float(cz) + r * sin(t))
                }
            }
    }

    static func circle(_ r: Float, _ count: Int = 64, x: Float = 0, z: Float = 0) -> [SIMD2<Float>] {
        (0..<count).map { let t = Float($0) / Float(count) * 2 * .pi; return SIMD2(x + r * cos(t), z + r * sin(t)) }
    }

    /// A knurled edge: `teeth` ridges `depth` high.
    static func knurled(_ r: Float, teeth: Int, depth: Float) -> [SIMD2<Float>] {
        (0..<teeth).flatMap { k -> [SIMD2<Float>] in
            [(0.0, 0.0), (0.18, 1.0), (0.52, 1.0), (0.7, 0.0)].map { at, high in
                let t = (Float(k) + Float(at)) / Float(teeth) * 2 * .pi, q = r - depth * (1 - Float(high))
                return SIMD2(q * cos(t), q * sin(t))
            }
        }
    }

    /// A rounded box, middle at the origin.
    static func box(_ w: Float, _ h: Float, _ d: Float, corner: Float = 0.6, edge: Float = 0.4) -> Geo {
        plate(rounded(w, d, corner, steps: 5), -h / 2, h / 2, top: edge, bottom: edge)
    }

    // MARK: lathe

    /// A profile of (radius, y) from bottom to top on the outside, turned about y. Softer corners than `crease` are smooth.
    static func turned(_ profile: [(Float, Float)], segments: Int = 96, crease: Float = 30) -> Geo {
        var g = Geo()
        let limit = cos(crease * .pi / 180)
        let q = profile.map { SIMD2($0.0, $0.1) }
        let normals = (0..<q.count - 1).map { k -> SIMD2<Float> in let d = simd_normalize(q[k + 1] - q[k]); return SIMD2(d.y, -d.x) }
        var along: Float = 0
        for k in 0..<q.count - 1 {
            var a = normals[k], b = normals[k]
            if k > 0, simd_dot(normals[k - 1], a) > limit { a = simd_normalize(normals[k - 1] + a) }
            if k + 1 < normals.count, simd_dot(normals[k + 1], b) > limit { b = simd_normalize(normals[k + 1] + normals[k]) }
            let base = UInt32(g.p.count), length = simd_distance(q[k], q[k + 1]), around = max(q[k].x, q[k + 1].x) * 2 * .pi
            for s in 0...segments {
                let t = Float(s) / Float(segments), c = cos(t * 2 * .pi), d = sin(t * 2 * .pi)
                g.p += [SIMD3(q[k].x * c, q[k].y, q[k].x * d), SIMD3(q[k + 1].x * c, q[k + 1].y, q[k + 1].x * d)]
                g.n += [SIMD3(a.x * c, a.y, a.x * d), SIMD3(b.x * c, b.y, b.x * d)]
                g.uv += [SIMD2(t * around, along), SIMD2(t * around, along + length)]
            }
            for s in 0..<UInt32(segments) { let v = base + s * 2; g.i += [v, v + 1, v + 2, v + 2, v + 1, v + 3] }
            along += length
        }
        return g
    }

    /// Rings of as many points each, joined from the first to the last (up on the outside, down on the inside): what is not
    /// round enough for a lathe.
    static func loft(_ rings: [(o: [SIMD2<Float>], y: Float)], crease: Float = 40) -> Geo {
        var g = Geo()
        let c = rings[0].o.count, limit = cos(crease * .pi / 180)
        func at(_ k: Int, _ j: Int) -> SIMD3<Float> { let q = rings[k].o[(j + c) % c]; return SIMD3(q.x, rings[k].y, q.y) }
        let normals = (0..<rings.count - 1).map { k in (0..<c).map { j -> SIMD3<Float> in
            let n = simd_cross(at(k + 1, j) - at(k, j), at(k, j + 1) + at(k + 1, j + 1) - at(k, j - 1) - at(k + 1, j - 1)), l = simd_length(n)
            return l > 1e-6 ? n / l : SIMD3(0, 1, 0)
        } }
        for k in 0..<rings.count - 1 {
            let base = UInt32(g.p.count)
            for j in 0...c {
                let n = normals[k][j % c]
                var a = n, b = n
                if k > 0, simd_dot(normals[k - 1][j % c], n) > limit { a = simd_normalize(n + normals[k - 1][j % c]) }
                if k + 1 < normals.count, simd_dot(normals[k + 1][j % c], n) > limit { b = simd_normalize(n + normals[k + 1][j % c]) }
                g.p += [at(k, j), at(k + 1, j)]; g.n += [a, b]
                g.uv += [SIMD2(Float(j) / Float(c), rings[k].y), SIMD2(Float(j) / Float(c), rings[k + 1].y)]
            }
            for j in 0..<UInt32(c) { let v = base + j * 2; g.i += [v, v + 1, v + 2, v + 2, v + 1, v + 3] }
        }
        return g
    }

    /// A round thread along `path`, `r` thick at its start and `end` at its end.
    static func thread(_ path: [SIMD3<Float>], _ r: Float, end: Float, sides: Int = 8) -> Geo {
        var g = Geo()
        for (k, q) in path.enumerated() {
            let d = simd_normalize(path[min(k + 1, path.count - 1)] - path[max(k - 1, 0)]), a = simd_normalize(simd_cross(d, SIMD3(0.1, 0.2, 1))), b = simd_cross(d, a)
            let w = r + (end - r) * Float(k) / Float(max(path.count - 1, 1))
            for j in 0...sides {
                let t = Float(j) / Float(sides) * 2 * .pi, n = a * cos(t) + b * sin(t)
                g.p.append(q + n * w); g.n.append(n); g.uv.append(SIMD2(Float(j) / Float(sides), Float(k)))
            }
            if k > 0 { for j in 0..<UInt32(sides) { let v = UInt32(g.p.count) - UInt32(2 * (sides + 1)) + j, w = v + UInt32(sides + 1); g.i += [v, v + 1, w, w, v + 1, w + 1] } }
        }
        return g
    }

    /// A flat label, `uv` 0…1, face up (+y), its top towards −z.
    static func label(_ w: Float, _ d: Float) -> Geo {
        Geo(p: [SIMD3(-w / 2, 0, -d / 2), SIMD3(w / 2, 0, -d / 2), SIMD3(-w / 2, 0, d / 2), SIMD3(w / 2, 0, d / 2)],
            n: Array(repeating: SIMD3(0, 1, 0), count: 4), uv: [SIMD2(0, 1), SIMD2(1, 1), SIMD2(0, 0), SIMD2(1, 0)], i: [0, 2, 1, 1, 2, 3])
    }

    /// A label bent round an upright cylinder (degrees; 0 = +x, 90 = +z), `uv` 0…1, seen from outside.
    static func band(_ r: Float, _ h: Float, from a: Float, to b: Float, segments: Int = 48) -> Geo {
        var g = Geo()
        for s in 0...segments {
            let u = Float(s) / Float(segments), t = (a + (b - a) * u) * .pi / 180
            for (y, v) in [(-h / 2, Float(0)), (h / 2, Float(1))] {
                g.p.append(SIMD3(r * cos(t), y, r * sin(t))); g.n.append(SIMD3(cos(t), 0, sin(t))); g.uv.append(SIMD2(b > a ? 1 - u : u, v))
            }
        }
        for s in 0..<UInt32(segments) { let v = s * 2; g.i += b > a ? [v, v + 1, v + 2, v + 2, v + 1, v + 3] : [v, v + 2, v + 1, v + 1, v + 2, v + 3] }
        return g
    }
}
