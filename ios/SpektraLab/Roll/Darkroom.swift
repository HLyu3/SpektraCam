//  Darkroom.swift — the bench of 一卷's darkroom, modelled in millimetres as the camera is: a developing tank with its reel, the
//  beakers, the clock and the sink on one side; the easel under the enlarger and three trays on the other. The bench is y = 0,
//  z towards you. What moves is an entity of its own; `DarkroomStage` puts it where the work has it.

import CoreGraphics
import Foundation
import RealityKit
import simd

@available(iOS 18.0, *)
@MainActor
final class Darkroom {
    let root = Entity(), mats: RollMaterials
    // The tank.
    let wet = Entity(), tank = Entity(), lid = Entity(), cap = Entity(), reel = Entity(), wound = Entity(), cassette = Entity(), tail = Entity()
    let clock = Entity(), minute = Entity(), second = Entity(), strip = Entity()
    private(set) var beakers: [Beaker] = []
    let stream = ModelEntity()
    // The enlarger.
    let dry = Entity(), paper = Entity(), beam = ModelEntity()
    private(set) var trays: [Entity] = []
    private(set) var waters: [ModelEntity] = []

    @MainActor final class Beaker {
        let root = Entity(), liquid = ModelEntity(), home: SIMD3<Float>
        var tint: PhysicallyBasedMaterial, shown = SIMD2<Float>(-1, 0)
        init(home: SIMD3<Float>, tint: PhysicallyBasedMaterial) { self.home = home; self.tint = tint }
    }

    /// Where things stand.
    nonisolated static let tankHome = SIMD3<Float>(42, 0, 12), sink = SIMD3<Float>(196, 0, 34), reelHome = SIMD3<Float>(42, 24, 60), cassetteHome = SIMD3<Float>(-46, 24, 62)
    nonisolated static let lidHome = SIMD3<Float>(-150, -76, 96), beakerHigh: Float = 108
    nonisolated static let easel = SIMD3<Float>(0, 0, 0), sheet = SIMD2<Float>(168, 118), picture = SIMD2<Float>(150, 100)
    nonisolated static func tray(_ k: Int) -> SIMD3<Float> { SIMD3(262 + Float(k) * 236, 0, 0) }
    nonisolated static let onEasel: Float = 13.4, inTray: Float = 13

    init() throws {
        mats = try RollMaterials()
        root.scale = SIMD3(repeating: 0.01)
        root.addChild(wet); root.addChild(dry)
        dry.isEnabled = false
    }

    @discardableResult
    private func add(_ g: Geo, _ m: any Material, to parent: Entity) throws -> ModelEntity {
        let e = ModelEntity(mesh: try g.mesh(), materials: [m])
        parent.addChild(e)
        return e
    }

    /// The bench: black laminate, wiped, with a pool of light that runs out into the dark.
    private func bench(_ parent: Entity, width: Float, at x: Float) throws {
        var m = RollMaterials.plain(grey(1), metal: 0, rough: 0.42)
        let e = Engraving(10, 10, dots: 51.2, ground: grey(0))
        let g = CGGradient(colorsSpace: nil, colors: [grey(1), grey(0.8), grey(0.25), grey(0)] as CFArray, locations: [0, 0.3, 0.68, 1])!
        e.c.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 4.9, options: [])
        m.baseColor = .init(tint: tint(rgb(0.30, 0.295, 0.29)), texture: try RollMaterials.texture(e.image()))
        m.specular = .init(scale: 0.22, texture: m.baseColor.texture)          // or its far edge mirrors the lamps
        try add(Geo.label(width, width * 0.72).moved(x, 0, 0), m, to: parent)
    }

    private var shades: Float = 0
    private func shade(_ w: Float, _ d: Float, _ strength: CGFloat = 0.85, core: CGFloat = 0.6) throws -> ModelEntity {
        shades += 0.03                                                          // on one height they would cut into each other
        return ModelEntity(mesh: try Geo.label(w, d).moved(0, 0.2 + shades, 0).mesh(), materials: [try RollMaterials.shade(strength, core: core)])
    }

    /// The shades of what is picked up. They stay on the bench under it, wider and fainter the higher it is held.
    private var shadows: [(shade: ModelEntity, of: Entity, high: Float, wide: Float)] = []

    private func stand(_ e: Entity, in parent: Entity, high: Float, wide: Float, on shade: ModelEntity) {
        parent.addChild(e); parent.addChild(shade); shadows.append((shade, e, high, wide))
    }

    func layShadows() {
        for s in shadows {
            let middle = s.of.position + s.of.orientation.act(SIMD3(0, s.high / 2, 0)), up = abs(s.of.orientation.act(SIMD3(0, 1, 0)).y)
            let lift = max(middle.y - (s.high * up + s.wide * max(1 - up * up, 0).squareRoot()) / 2, 0)
            s.shade.position = SIMD3(middle.x, 0, middle.z)
            s.shade.scale = SIMD3(1 + lift / 160, 1, 1 + lift / 160)
            RollMaterials.fade(s.shade, to: max(1 - lift / 75, 0))
        }
    }

    private static func plastic(_ c: CGColor, rough: Float = 0.38, coat: Float = 0.25) -> PhysicallyBasedMaterial { RollMaterials.plain(c, metal: 0, rough: rough, coat: coat) }

    // MARK: the tank

    /// What a beaker holds: its number, its name, its colour and how much of what lies behind it is hidden.
    struct Label { let name: String, colour: CGColor, body: Float }

    func buildTank(_ labels: [Label], film: CGColor, shell: CGImage) throws {
        try bench(wet, width: 1500, at: 0)
        // The body, its foot and the thread of its rim.
        try stand(tank, in: wet, high: 88, wide: 94, on: shade(168, 168)); tank.position = Self.tankHome
        let black = Self.plastic(rgb(0.045, 0.045, 0.048)), soft = Self.plastic(rgb(0.10, 0.10, 0.105), rough: 0.62, coat: 0)
        try add(Geo.turned([(0, 0.6), (43, 0.6), (43.6, 0), (46, 0), (47, 1), (47, 6), (45.6, 7.4), (45.2, 9), (45.9, 74), (46.4, 76), (46.4, 88), (45.6, 88.6), (44.2, 88.6), (43.6, 87.6), (43.2, 6), (0, 5)]), black, to: tank)
        for k in 0..<4 { try add(Geo.turned([(45.6, 0), (46.05, 0.5), (46.05, 1.1), (45.6, 1.6)]).moved(0, 20 + Float(k) * 14, 0), black, to: tank) }
        // The funnel that screws on, and the soft cap over it.
        tank.addChild(lid); lid.position = Self.lidHome
        try add(Geo.plate(Geo.knurled(50.2, teeth: 44, depth: 1.3), 76, 97, top: 0.8, bottom: 0.8), black, to: lid)
        try add(Geo.turned([(48.4, 97), (49.4, 98), (49.4, 108), (48.6, 109.2), (47, 109.2), (46, 108), (44, 103), (18, 92), (16.4, 90), (16.4, 78)]), soft, to: lid)
        try add(Geo.turned([(16.4, 80), (0, 80)]), mats.void, to: lid)
        lid.addChild(cap)
        try add(Geo.turned([(49.5, 103), (51.4, 103.4), (51.8, 104.4), (51.8, 108), (51, 109), (51, 113.6), (50, 115.6), (47, 116.6), (40, 116.9), (39, 116.2), (28, 116.2), (27, 116.9), (0, 117)]), soft, to: cap)
        try add(Geo.box(16, 2.2, 9, corner: 3, edge: 0.8).moved(55, 105.4, 0), soft, to: cap)
        // The reel: two spiral cheeks on the black core that hands the liquid down.
        wet.addChild(reel); reel.position = Self.reelHome
        let ivory = Self.plastic(rgb(0.80, 0.775, 0.70), rough: 0.5, coat: 0.12)
        for (y, up) in [(Float(-20.5), Float(1)), (20.5, -1)] {
            var profile: [(Float, Float)] = [(42.4, -1.4), (43, -0.9), (43, 0.9), (42.4, 1.4)]
            for k in 0..<13 { let r = 41.4 - Float(k) * 1.75; profile += [(r, 1.4), (r - 0.35, 0.3), (r - 0.95, 0.3), (r - 1.3, 1.4)] }
            profile += [(17.5, 1.4), (17.5, -1.4), (42.4, -1.4)]
            var g = Geo.turned(profile, segments: 72)
            if up < 0 { g = g.turned(180, about: SIMD3(1, 0, 0)) }
            // Six openings between the spokes would hide in the grooves; the light through them is painted on instead.
            try add(g.moved(0, y, 0), ivory, to: reel)
            for k in 0..<6 { try add(Geo.box(26, 0.5, 5.2, corner: 1.6, edge: 0.2).moved(29, 0, 0).turned(Float(k) * 60, about: SIMD3(0, 1, 0)).moved(0, y - 1.5 * up, 0), Self.plastic(rgb(0.62, 0.60, 0.53), rough: 0.6, coat: 0), to: reel) }
        }
        try add(Geo.turned([(12, -24), (12.6, -23), (12.6, 40), (12, 41), (10.4, 41), (10.4, -24)]), black, to: reel)
        try add(Geo.turned([(17.6, -21.8), (17.6, 21.8)]), ivory, to: reel)
        reel.addChild(wound)
        // The cassette the film comes out of.
        wet.addChild(cassette); cassette.position = Self.cassetteHome
        try RollCamera.cassette(in: cassette, mats, label: shell)
        try cassette.addChild({ let s = try shade(52, 52); s.position.y = -Self.cassetteHome.y; return s }())
        wet.addChild(tail)
        filmCoat = try RollCamera.filmMaterials(film)
        // Beakers in the order they are used.
        let step: Float = labels.count > 3 ? 63 : 74, last: Float = -52
        for (k, l) in labels.enumerated() {
            var m = RollMaterials.plain(l.colour, metal: 0, rough: 0.05); m.blending = .transparent(opacity: .init(floatLiteral: l.body)); m.specular = 0.4
            let b = Beaker(home: SIMD3(last - Float(labels.count - 1 - k) * step, 0, 22 - Float(labels.count - 1 - k) * 5), tint: m)
            try beaker(b, String(k + 1), l.name)
            try stand(b.root, in: wet, high: 108, wide: 58, on: shade(88, 88, 0.6, core: 0.5)); beakers.append(b)
        }
        wet.addChild(stream); stream.isEnabled = false
        // The sink, and the clock on the wall side.
        try dish(at: Self.sink, in: wet, outer: SIMD2(176, 150), high: 34, RollMaterials.plain(rgb(0.72, 0.72, 0.71), metal: 1, rough: 0.3))
        let d = Entity(); d.position = Self.sink + SIMD3(0, 3.2, 0); wet.addChild(d)
        try add(Geo.turned([(15, 0), (15, 0.8), (13.4, 1), (12.6, 0.2), (0, 0.1)], segments: 48), mats.steel, to: d)
        for k in 0..<6 { let a = Float(k) * .pi / 3; try add(Geo.turned([(2, 0.24), (0, 0.26)], segments: 20).moved(7.6 * cos(a), 0, 7.6 * sin(a)), mats.void, to: d) }
        try dial()
        wet.addChild(strip); strip.isEnabled = false
    }

    private var filmCoat: [PhysicallyBasedMaterial] = []

    /// A beaker of clear plastic with a spout, a scale and its label.
    private func beaker(_ b: Beaker, _ number: String, _ name: String) throws {
        b.root.position = b.home
        func ring(_ r: Float, _ spout: Float = 0) -> [SIMD2<Float>] {
            (0..<72).map { k in let t = Float(k) / 72 * 2 * .pi, d = min(t, 2 * .pi - t), q = r + spout * exp(-(d / 0.24) * (d / 0.24)); return SIMD2(q * cos(t), q * sin(t)) }
        }
        let rings: [(o: [SIMD2<Float>], y: Float)] = [(ring(25), 0), (ring(26.4), 1.4), (ring(27.4), 92), (ring(27.8, 2.4), 100), (ring(29.2, 7), 107.4), (ring(29, 7), 108.2), (ring(27.6, 6.6), 107.8), (ring(26.2, 2), 100), (ring(25.8), 92), (ring(24.8), 3)]
        var clear = RollMaterials.plain(rgb(0.86, 0.90, 0.92), metal: 0, rough: 0.12, coat: 1); clear.blending = .transparent(opacity: .init(floatLiteral: 0.16)); clear.faceCulling = .none
        // Clear things are drawn far to near by their middles, which change places as the beaker is tipped: its own order instead.
        let order = ModelSortGroup(depthPass: nil)
        b.liquid.components.set(ModelSortGroupComponent(group: order, order: 1))
        try add(Geo.loft(rings), clear, to: b.root).components.set(ModelSortGroupComponent(group: order, order: 2))
        var foot = clear; foot.blending = .transparent(opacity: .init(floatLiteral: 0.35))
        try add(Geo.turned([(0, 1), (25, 1), (26.4, 2.4), (24.8, 3.4), (0, 3)]), foot, to: b.root).components.set(ModelSortGroupComponent(group: order, order: 0))
        b.root.addChild(b.liquid)
        let scale = Engraving(40, 90, dots: 14)
        for k in 0..<17 { scale.c.setFillColor(grey(0.96, 0.8)); scale.c.fill(CGRect(x: -19, y: -40 + CGFloat(k) * 5, width: k % 4 == 0 ? 7 : 4, height: 0.5)) }
        for k in 1..<4 { scale.text("\(k)00", -8.5, -40 + CGFloat(k) * 20, 2.4, grey(0.96, 0.8)) }
        try add(Geo.band(27.6, 90, from: 128, to: 45).moved(0, 50, 0), try RollMaterials.paint(scale), to: b.root).components.set(ModelSortGroupComponent(group: order, order: 3))
        // A strip of white tape with the pencil's number.
        let tape = Engraving(36, 24, dots: 24, ground: rgb(0.93, 0.915, 0.87))
        tape.text(number, -11.4, 0, 10, grey(0.08), font: "HelveticaNeue-Bold")
        let small = min(6.2, 20 / CGFloat(max(name.count, 1)) / (name.unicodeScalars.allSatisfy(\.isASCII) ? 0.75 : 1.5))
        tape.text(name, 5, 0, small, grey(0.10), font: "PingFangSC-Semibold")
        var m = RollMaterials.plain(grey(1), metal: 0, rough: 0.8); m.baseColor = .init(tint: .white, texture: try RollMaterials.texture(tape.image()))
        try add(Geo.band(28.1, 24, from: 128, to: 52).moved(0, 40, 0), m, to: b.root)
        try fill(b, level: 0.8)
    }

    /// The liquid at `level` (0…1) in a beaker tipped by `tilt` radians towards its spout: its surface stays level.
    func fill(_ b: Beaker, level: Float, tilt: Float = 0) throws {
        guard b.shown != SIMD2(level, tilt) else { return }
        b.shown = SIMD2(level, tilt)
        b.liquid.isEnabled = level > 0.004
        guard b.liquid.isEnabled else { return }
        let n = 48, lean = tan(min(tilt, 1.45)), middle = 3.4 + level * 98
        func top(_ x: Float) -> Float { min(max(middle + x * lean, 3.4), 106) }
        var g = Geo()
        for k in 0...n {
            let t = Float(k) / Float(n) * 2 * .pi, c = cos(t), s = sin(t)
            for (r, y) in [(Float(24.7), Float(3.4)), (25.3, top(25.3 * c))] { g.p.append(SIMD3(r * c, y, r * s)); g.n.append(SIMD3(c, 0, s)); g.uv.append(.zero) }
        }
        for k in 0..<UInt32(n) { let v = k * 2; g.i += [v, v + 1, v + 2, v + 2, v + 1, v + 3] }
        let up = simd_normalize(SIMD3(-lean, 1, 0)), rings = 5, base = UInt32(g.p.count)
        for q in 0...rings { for k in 0...n {
            let t = Float(k) / Float(n) * 2 * .pi, r = 25.3 * Float(q) / Float(rings), x = r * cos(t)
            g.p.append(SIMD3(x, top(x), r * sin(t))); g.n.append(up); g.uv.append(.zero)
        } }
        for q in 0..<UInt32(rings) { for k in 0..<UInt32(n) { let v = base + q * UInt32(n + 1) + k, w = v + UInt32(n + 1); g.i += [v, v + 1, w, w, v + 1, w + 1] } }
        b.liquid.model = ModelComponent(mesh: try g.mesh(), materials: [b.tint])
    }

    /// The stream from the spout into the funnel; nil = none.
    func pour(_ from: SIMD3<Float>?, to: SIMD3<Float>, _ tint: PhysicallyBasedMaterial?, thick: Float = 1) throws {
        stream.isEnabled = from != nil
        guard let from, let tint else { return }
        let path = (0...14).map { k -> SIMD3<Float> in let t = Float(k) / 14; return SIMD3(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t * t, from.z + (to.z - from.z) * t) }
        stream.model = ModelComponent(mesh: try Geo.thread(path, 3.2 * thick, end: 1.7 * thick).mesh(), materials: [tint])
    }

    /// A clock with numbers that glow: the long hand is the seconds', the short one the minutes'.
    private func dial() throws {
        clock.position = SIMD3(204, 0, -104); wet.addChild(clock)
        try clock.addChild(shade(190, 90, 0.7))
        let case_ = Entity(); case_.position = SIMD3(0, 66, 0); case_.orientation = simd_quatf(angle: -8 * .pi / 180, axis: SIMD3(1, 0, 0)); clock.addChild(case_)
        try add(Geo.plate(Geo.rounded(132, 132, 16), -20, 12, top: 4, bottom: 3).turned(90, about: SIMD3(1, 0, 0)), Self.plastic(rgb(0.075, 0.08, 0.085), rough: 0.45), to: case_)
        try add(Geo.turned([(58, 11.6), (59.6, 12), (59.6, 14.4), (58.4, 15), (56.6, 13), (56.4, 12.3)]).turned(90, about: SIMD3(1, 0, 0)), mats.chrome, to: case_)
        let e = Engraving(114, 114, dots: 9), glow = rgb(0.62, 0.95, 0.62)
        e.c.setFillColor(grey(0.012)); e.c.fillEllipse(in: CGRect(x: -57, y: -57, width: 114, height: 114))
        for k in 0..<60 {
            let a = CGFloat(90 - k * 6) * .pi / 180, long: CGFloat = k % 5 == 0 ? 6 : 3
            e.c.setStrokeColor(glow); e.c.setLineWidth(k % 5 == 0 ? 1.5 : 0.7)
            e.c.move(to: CGPoint(x: cos(a) * 54, y: sin(a) * 54)); e.c.addLine(to: CGPoint(x: cos(a) * (54 - long), y: sin(a) * (54 - long))); e.c.strokePath()
            if k % 5 == 0 { e.text(k == 0 ? "60" : "\(k)", cos(a) * 41, sin(a) * 41, 6.4, glow) }
        }
        for k in 0..<12 { let a = CGFloat(90 - k * 30) * .pi / 180; e.text(k == 0 ? "12" : "\(k)", cos(a) * 24, sin(a) * 24, 4, rgb(0.42, 0.66, 0.42)) }
        var m = try RollMaterials.paint(e)
        m.emissiveColor = .init(color: .black, texture: try RollMaterials.texture(e.image())); m.emissiveIntensity = 0.35
        try add(Geo.label(114, 114).turned(90, about: SIMD3(1, 0, 0)).moved(0, 0, 12.3), m, to: case_)
        var hand = RollMaterials.plain(rgb(0.7, 0.98, 0.7), metal: 0, rough: 0.5); hand.emissiveColor = .init(color: .init(red: 0.55, green: 1, blue: 0.55, alpha: 1)); hand.emissiveIntensity = 0.7
        for (e, long, wide, z) in [(minute, Float(26), Float(4), Float(13)), (second, 47, 1.8, 13.8)] {
            e.position.z = z; case_.addChild(e)
            try add(Geo.box(wide, long, 0.5, corner: 0.24, edge: 0.1).moved(0, long / 2 - 5, 0), hand, to: e)
        }
        try add(Geo.turned([(3.4, 0), (3.4, 1.6), (2.6, 2.2), (0, 2.3)], segments: 32).turned(90, about: SIMD3(1, 0, 0)).moved(0, 0, 13), mats.steel, to: case_)
        var glass = mats.clear; glass.blending = .transparent(opacity: .init(floatLiteral: 0.06))
        try add(Geo.turned([(56.6, 14), (40, 16), (20, 17), (0, 17.3)]).turned(90, about: SIMD3(1, 0, 0)), glass, to: case_)
    }

    /// The film on the reel, `share` of it, and the piece that still runs from the cassette.
    func wind(_ share: Float, tail out: Bool) throws {
        wound.children.removeAll(); tail.children.removeAll()
        guard filmCoat.count > 1 else { return }
        func ribbon(_ p: [SIMD2<Float>], _ y: Float, to parent: Entity) throws {
            let path = FilmPath(p); var g = Geo()
            for (k, q) in p.enumerated() {
                let d = simd_normalize(p[min(k + 1, p.count - 1)] - p[max(k - 1, 0)]), n = SIMD3(-d.y, 0, d.x)
                for (h, v) in [(Float(-17.5), Float(0)), (17.5, 1)] { g.p.append(SIMD3(q.x, y + h, q.y)); g.n.append(n); g.uv.append(SIMD2(path.at[k] / RollCamera.frameLength, v)) }
            }
            for k in 0..<UInt32(p.count - 1) { let v = k * 2; g.i += [v, v + 2, v + 1, v + 1, v + 2, v + 3] }
            try add(g, filmCoat[1], to: parent)
        }
        if share > 0.01 {
            // From the outside in, as the reel draws it.
            let turns = 9 * share
            try ribbon((0...Int(turns * 40)).map { k in let t = Float(k) / 40, a = -t * 2 * Float.pi, r = 41 - t * 2.4; return SIMD2(r * cos(a), r * sin(a)) }, 0, to: wound)
        }
        if out {
            let a = SIMD2(Self.cassetteHome.x + 13, Self.cassetteHome.z + 8), b = SIMD2(Self.reelHome.x - 20, Self.reelHome.z + 36.5)
            try ribbon((0...20).map { k in let t = Float(k) / 20; return a + (b - a) * t + SIMD2(0, 3.4 * sin(t * .pi)) }, Self.reelHome.y, to: tail)
        }
    }

    /// The developed strip as it comes off the reel, `picture` its frames side by side.
    func hang(_ picture: CGImage, frames: Int) throws {
        strip.children.removeAll()
        stripLong = Float(frames) * RollCamera.frameLength
        var m = UnlitMaterial(applyPostProcessToneMap: true); m.color = .init(tint: .init(white: 0.8, alpha: 1), texture: try RollMaterials.texture(picture)); m.faceCulling = .none
        try add(Geo.label(stripLong, 35).turned(90, about: SIMD3(1, 0, 0)).turned(-90, about: SIMD3(0, 0, 1)).moved(0, stripLong / 2, 0), m, to: strip)
    }
    private(set) var stripLong: Float = 190

    // MARK: trays

    /// An open dish with sloping sides and a rolled rim.
    @discardableResult
    private func dish(at place: SIMD3<Float>, in parent: Entity, outer: SIMD2<Float>, high: Float, _ m: PhysicallyBasedMaterial) throws -> Entity {
        let e = Entity(), shade = try shade(outer.x * 1.24, outer.y * 1.28, 0.75, core: 0.62)
        for part in [e, shade] { part.position = place; parent.addChild(part) }
        func o(_ inset: Float, _ r: Float) -> [SIMD2<Float>] { Geo.rounded(outer.x - 2 * inset, outer.y - 2 * inset, r) }
        try add(Geo.loft([(o(13, 12), 0), (o(11.5, 13), 1), (o(4, 17), high - 4), (o(0.6, 19), high - 3), (o(0, 20), high - 2), (o(0.4, 19.6), high - 0.6), (o(1.8, 18.6), high), (o(3.6, 17.4), high - 0.8), (o(4.8, 16.6), high - 3), (o(13, 12), 3.6), (o(14.6, 11), 2.6), (o(16.6, 10), 2.4)]), m, to: e)
        try add(Geo.plate(o(16.4, 10), 2, 2.4), m, to: e)
        return e
    }

    func buildTrays(_ names: [String], silver: Bool) throws {
        try bench(dry, width: 2600, at: 330)
        // The easel: a weighted board, a white ground for focusing, four steel blades that leave the print its border.
        let board = Entity(); board.position = Self.easel; dry.addChild(board)
        try board.addChild(shade(330, 270, 0.8, core: 0.66))
        try add(Geo.plate(Geo.rounded(258, 204, 5), 0, 12, top: 1, bottom: 0.5), Self.plastic(rgb(0.10, 0.10, 0.105), rough: 0.6, coat: 0), to: board)
        try add(Geo.box(200, 0.4, 150, corner: 1, edge: 0.1).moved(0, 12.2, 0), Self.plastic(rgb(0.78, 0.68, 0.22), rough: 0.7, coat: 0), to: board)
        let w = Self.picture.x, d = Self.picture.y
        for (x, z, bw, bd) in [(Float(0), -d / 2 - 11, w + 60, Float(22)), (0, d / 2 + 11, w + 60, 22), (-w / 2 - 11, 0, 22, d + 58), (w / 2 + 11, 0, 22, d + 58)] {
            try add(Geo.box(bw, 0.9, bd, corner: 1, edge: 0.2).moved(x, bw > bd ? 14.6 : 15.4, z), mats.blackMetal, to: board)
        }
        let rule = Engraving(CGFloat(w), 8, dots: 16)
        for k in 0...Int(w / 5) { rule.c.setFillColor(grey(0.85)); rule.c.fill(CGRect(x: -CGFloat(w) / 2 + CGFloat(k) * 5, y: -4, width: 0.4, height: k % 2 == 0 ? 3.6 : 2)) }
        for k in 1..<Int(w / 20) { rule.text("\(k * 2)", -CGFloat(w) / 2 + CGFloat(k) * 20, 1.8, 2.4, grey(0.85)) }
        try add(Geo.label(w, 8).moved(0, 15.1, -d / 2 - 6), try RollMaterials.paint(rule), to: board)
        // What the enlarger throws on it.
        beam.model = ModelComponent(mesh: try Geo.label(w, d).moved(0, Self.onEasel + 0.7, 0).mesh(), materials: [UnlitMaterial(color: .black)])
        beam.isEnabled = false; dry.addChild(beam)
        let colours = [rgb(0.62, 0.10, 0.08), rgb(0.80, 0.79, 0.76), rgb(0.20, 0.23, 0.27)]
        for (k, name) in names.enumerated() {
            let t = try dish(at: Self.tray(k), in: dry, outer: SIMD2(222, 176), high: 40, Self.plastic(colours[k % 3], rough: 0.32, coat: 0.5)); trays.append(t)
            let tape = Engraving(52, 13, dots: 20, ground: rgb(0.93, 0.915, 0.87))
            tape.text("\(k + 1)  \(name)", 0, 0, 5.2, grey(0.1), font: "PingFangSC-Semibold")
            var m = RollMaterials.plain(grey(1), metal: 0, rough: 0.85); m.baseColor = .init(tint: .white, texture: try RollMaterials.texture(tape.image()))
            try add(Geo.label(52, 13).moved(0, 0.4, 100), m, to: t)
            // The liquid: a skin that moves and mirrors the lamp.
            var skin = RollMaterials.plain(silver || k > 0 ? rgb(0.55, 0.58, 0.60) : rgb(0.50, 0.42, 0.40), metal: 0, rough: 0.04, coat: 1)
            skin.blending = .transparent(opacity: .init(floatLiteral: 0.13)); skin.normal = .init(texture: Self.ripple)
            let water = try add(Geo.plate(Geo.rounded(222 - 22, 176 - 22, 14), 21, 21.2).tiled(120), skin, to: t)
            waters.append(water)
        }
        dry.addChild(paper); paper.position = SIMD3(0, Self.onEasel, 0)
        try add(Geo.label(Self.sheet.x, Self.sheet.y), Self.plastic(grey(0.86), rough: 0.35, coat: 0.3), to: paper).name = "sheet"
        paper.isEnabled = false
    }

    private static let ripple: PhysicallyBasedMaterial.Texture? = {
        // A few long swells that repeat.
        let n = 256
        var h = [Float](repeating: 0, count: n * n)
        let waves: [(Float, Float, Float, Float)] = [(1, 2, 0.4, 1), (-2, 1, 1.9, 0.7), (3, -1, 0.7, 0.5), (2, 4, 2.6, 0.32), (-5, 3, 4.1, 0.2), (4, 6, 5.3, 0.14)]
        for y in 0..<n { for x in 0..<n { for w in waves { h[y * n + x] += w.3 * sin((w.0 * Float(x) + w.1 * Float(y)) / Float(n) * 2 * .pi + w.2) } } }
        return try? RollMaterials.texture(Relief(size: n, h: h).normals(0.9), .normal)
    }()

    /// The liquids' skins drift.
    func drift(_ t: Float) {
        for (k, w) in waters.enumerated() {
            guard var m = w.model?.materials.first as? PhysicallyBasedMaterial else { continue }
            m.textureCoordinateTransform = .init(offset: SIMD2(t * 0.03 + Float(k) * 0.37, sin(t * 0.7 + Float(k)) * 0.05))
            w.model?.materials = [m]
        }
    }

    /// The paper's face.
    func face(_ t: TextureResource?) {
        guard let e = paper.findEntity(named: "sheet") as? ModelEntity, var m = e.model?.materials.first as? PhysicallyBasedMaterial else { return }
        m.baseColor = .init(tint: t == nil ? .init(white: 0.86, alpha: 1) : .white, texture: t.map { .init($0) }); e.model?.materials = [m]
    }

    /// The negative under the enlarger's lamp, `light` 0…1.
    func project(_ t: TextureResource?, light: Float) {
        beam.isEnabled = light > 0.01
        guard light > 0.01, let t else { return }
        var m = UnlitMaterial(applyPostProcessToneMap: true); m.color = .init(tint: .init(white: 1, alpha: 1), texture: .init(t)); m.blending = .transparent(opacity: .init(floatLiteral: light))
        beam.model?.materials = [m]
    }
}
