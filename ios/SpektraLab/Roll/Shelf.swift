//  Shelf.swift — 胶卷架, modelled in millimetres: a board on the darkroom's wall where rolls stand until somebody has the time.
//  The board's top is y = 0, the wall behind it, z towards you. An exposed roll is a cassette, a developed one a loose coil of
//  its film; a paper tag on the board's edge says which it is. What moves is `ShelfStage`'s.

import CoreGraphics
import RealityKit
import simd

@available(iOS 18.0, *)
@MainActor
final class RollShelf {
    struct Item {
        let label: CGImage
        /// Developed: its film, `frames` long, and what of it is solid (white); nil while the roll is still in its cassette.
        var film: (picture: CGImage, solid: CGImage, frames: Int)?
        let name: String, line: String, day: String
    }

    static let step: Float = 54, front: Float = 34, stands: Float = 2
    let root = Entity()
    private let mats: RollMaterials, ground: PhysicallyBasedMaterial

    init() throws {
        mats = try RollMaterials()
        ground = try RollMaterials.shade(0.8, core: 0.5)
        root.scale = SIMD3(repeating: 0.01)
        let wood = try Self.wood()
        for y in [Float(0), 86] { try add(Geo.box(1700, 15, 84, corner: 1.2, edge: 0.9).tiled(170).moved(0, y - 7.5, Self.front - 42), wood, to: root) }
        // The wall: dark plaster, with the lamp's light on the part that is looked at.
        let e = Engraving(10, 10, dots: 51.2, ground: grey(0.12))
        let g = CGGradient(colorsSpace: nil, colors: [grey(1), grey(0.78), grey(0.36), grey(0.12)] as CFArray, locations: [0, 0.3, 0.68, 1])!
        e.c.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 5, options: [])
        var m = RollMaterials.plain(grey(1), metal: 0, rough: 0.95)
        m.baseColor = .init(tint: tint(rgb(0.62, 0.64, 0.60)), texture: try RollMaterials.texture(e.image())); m.specular = 0.1
        try add(Geo.label(1100, 460).turned(90, about: SIMD3(1, 0, 0)).moved(0, 40, Self.front - 83), m, to: root)
    }

    @discardableResult
    private func add(_ g: Geo, _ m: any Material, to parent: Entity) throws -> ModelEntity {
        let e = ModelEntity(mesh: try g.mesh(), materials: [m]); parent.addChild(e); return e
    }

    /// A roll, its foot at its origin, and the tag that belongs to it.
    func roll(_ i: Item, turned: Float) throws -> (roll: Entity, tag: Entity) {
        let e = Entity(), body = Entity(); e.addChild(body)
        body.orientation = simd_quatf(angle: turned * .pi / 180, axis: SIMD3(0, 1, 0))
        let shade = ModelEntity(mesh: try Geo.label(44, 44).mesh(), materials: [ground]); shade.name = "shade"; shade.position.y = 0.25; e.addChild(shade)
        if let film = i.film {
            body.position.y = 17.6
            try coil(film, in: body)
        } else {
            body.position.y = 23.5
            try RollCamera.cassette(in: body, mats, label: i.label)
        }
        var paper = RollMaterials.plain(grey(1), metal: 0, rough: 0.9); paper.specular = 0.2
        paper.baseColor = .init(tint: tint(grey(0.86)), texture: try RollMaterials.texture(Self.tag(i)))
        let tag = Entity()
        try add(Geo.label(42, 13).turned(90, about: SIMD3(1, 0, 0)), paper, to: tag)
        return (e, tag)
    }

    /// Developed film as it curls up by itself, its pictures outwards.
    private func coil(_ film: (picture: CGImage, solid: CGImage, frames: Int), in parent: Entity) throws {
        var m = RollMaterials.plain(grey(1), metal: 0, rough: 0.25)
        m.baseColor = .init(tint: .white, texture: try RollMaterials.texture(film.picture))
        m.blending = .transparent(opacity: .init(scale: 1, texture: try RollMaterials.texture(film.solid, .raw)))
        m.opacityThreshold = 0.5; m.faceCulling = .none; m.specular = 0.7
        let long = RollCamera.frameLength * Float(film.frames)
        // From the inside out; the loose end lies at the back, the first picture in the middle of the front (301 mm along the film).
        var g = Geo(), along: Float = 0, was = SIMD2<Float>.zero
        let n = 170
        for k in 0...n {
            let t = Float(k) / 40, a = t * 2 * Float.pi + .pi, r = 9.5 + 1.75 * t, q = SIMD2(r * cos(a), r * sin(a))
            if k > 0 { along += simd_distance(q, was) }
            was = q
            for (y, v) in [(Float(-17.5), Float(0)), (17.5, 1)] { g.p.append(SIMD3(q.x, y, q.y)); g.n.append(SIMD3(cos(a), 0, sin(a))); g.uv.append(SIMD2((301 - along) / long + 0.5 / Float(film.frames), v)) }
        }
        for k in 0..<UInt32(n) { let v = k * 2; g.i += [v, v + 1, v + 2, v + 2, v + 1, v + 3] }
        try add(g, m, to: parent)
    }

    private static func tag(_ i: Item) -> CGImage {
        let e = Engraving(42, 13, dots: 26, ground: rgb(0.95, 0.925, 0.86)), ink = rgb(0.13, 0.12, 0.13)
        func size(_ s: String, _ most: CGFloat, _ width: CGFloat) -> CGFloat { min(most, width / CGFloat(s.reduce(0) { $0 + ($1.isASCII ? 0.82 : 1.5) })) }
        e.text(i.name, 0, 2.5, size(i.name, 2.7, 37), ink)
        e.c.setFillColor(rgb(0.72, 0.16, 0.10)); e.c.fill(CGRect(x: -18.5, y: -0.55, width: 37, height: 0.28))
        let line = i.line + "   " + i.day
        e.text(line, 0, -3.3, size(line, 2.1, 36), ink)
        return e.image()
    }

    /// Oiled oak, its grain along x.
    private static func wood() throws -> PhysicallyBasedMaterial {
        let e = Engraving(20, 20, dots: 51.2, ground: rgb(0.50, 0.32, 0.185))
        var s = Seeded(5)
        func one() -> CGFloat { .random(in: 0...1, using: &s) }
        for _ in 0..<900 {
            let y = one() * 20 - 10, wave = (one() - 0.5) * 0.5, dark = one() < 0.6
            let p = CGMutablePath(); p.move(to: CGPoint(x: -10, y: y)); p.addCurve(to: CGPoint(x: 10, y: y), control1: CGPoint(x: -3, y: y + wave), control2: CGPoint(x: 3, y: y - wave))
            e.c.setStrokeColor(dark ? rgb(0.20, 0.11, 0.055, 0.10 + one() * 0.22) : rgb(0.78, 0.56, 0.36, 0.05 + one() * 0.12)); e.c.setLineWidth(0.015 + one() * 0.09)
            e.c.addPath(p); e.c.strokePath()
        }
        var m = RollMaterials.plain(grey(1), metal: 0, rough: 0.5)
        m.baseColor = .init(tint: .white, texture: try RollMaterials.texture(e.image())); m.specular = 0.35
        return m
    }
}
