//  RollCamera.swift — the film camera of 一卷: a rangefinder of our own drawing, every part modelled in millimetres (a
//  135 cassette is 47 mm high, the gate 36 × 24). Seen from behind: x to the right, y up, z towards you; the lens looks
//  away (−z). The moving parts are entities of their own; `pose` puts them where the roll's state has them.

import CoreGraphics
import Foundation
import RealityKit
import simd

@available(iOS 18.0, *)
@MainActor
final class RollCamera {
    nonisolated static let shutters = ["1000", "500", "250", "125", "60", "30", "15", "8", "4", "2", "1", "B"]
    nonisolated static let apertures = ["2", "2.8", "4", "5.6", "8", "11", "16"]

    /// Marks round the counter: S, one blank, then 1, 2, 3 … (so the second wind after S brings the first frame).
    nonisolated static let counts = 40

    /// The scene, in millimetres (the root scales it down), and the camera in it: lifted and turned over on its own.
    let root = Entity(), body = Entity()
    let door = Entity(), lever = Entity(), counter = Entity(), rewind = Entity(), crank = Entity()
    let shutterDial = Entity(), button = Entity(), apertureRing = Entity(), focusRing = Entity(), rewindButton = Entity()
    let cassette = Entity(), spool = Entity(), sprocket = Entity(), curtain = Entity(), film = Entity(), memo = Entity()
    let blades = ModelEntity()
    let mats: RollMaterials
    var filmCoats: [PhysicallyBasedMaterial]?

    nonisolated static let deck: Float = 30, gateY: Float = -7.5, filmZ: Float = 9.2
    nonisolated static let cassetteX: Float = -50, spoolX: Float = 47, leverX: Float = 41, dialX: Float = 23, counterX: Float = 58.6, counterZ: Float = -5.6, releaseX: Float = 26
    private static let outline = Geo.rounded(138, 33, 13.5, steps: 16)
    /// The leather's: a hair inside the metal above and under it.
    private static let skin = Geo.rounded(137, 32, 13, steps: 16)

    init() throws {
        mats = try RollMaterials()
        root.scale = SIMD3(repeating: 0.01)
        root.addChild(body)
        try shell(); try base(); try back(); try inside(); try topPlate(); try lens(); try loaded()
    }

    @discardableResult
    private func add(_ g: Geo, _ m: any Material, to parent: Entity? = nil) throws -> ModelEntity {
        let e = ModelEntity(mesh: try g.mesh(), materials: [m])
        (parent ?? body).addChild(e)
        return e
    }

    /// The outline cut at z: the part behind it (`back`) or in front of it.
    private static func slice(_ o: [SIMD2<Float>], at z: Float, back: Bool) -> [SIMD2<Float>] {
        var out: [SIMD2<Float>] = []
        for k in o.indices {
            let a = o[k], b = o[(k + 1) % o.count], ina = (a.y > z) == back, inb = (b.y > z) == back
            if ina { out.append(a) }
            if ina != inb { let t = (z - a.y) / (b.y - a.y); out.append(SIMD2(a.x + (b.x - a.x) * t, z)) }
        }
        return out
    }

    /// Whether a point of the middle section is on the camera's outside.
    private static func outside(_ p: SIMD3<Float>) -> Bool {
        let q = SIMD2(abs(p.x) - 55.5, abs(p.z) - 3), d = simd_length(simd_max(q, .zero)) + min(max(q.x, q.y), 0) - 13
        return d > -0.25
    }

    // MARK: body

    private func shell() throws {
        // Base plate, and a thin bright line above and under the leather.
        try add(Geo.plate(Self.outline, -38, -31, top: 0.5, bottom: 1.6).tiled(9), mats.chrome)
        // The middle: one section pushed up, the two film chambers, the sprocket's slot and the light box cut in from behind.
        let front = Self.slice(Self.skin, at: 12, back: false)
        guard let r = front.firstIndex(where: { $0.y == 12 && $0.x > 0 }), let l = front.firstIndex(where: { $0.y == 12 && $0.x < 0 }) else { return }
        func bay(_ x: Float) -> [SIMD2<Float>] { (0...24).map { let t = -Float($0) / 24 * .pi; return SIMD2(x + 14 * cos(t), 14 * sin(t)) } }
        let cut: [SIMD2<Float>] = [SIMD2(61, 12)] + bay(Self.spoolX) + [SIMD2(20.5, 0), SIMD2(20.5, 6.5), SIMD2(19, 6.5), SIMD2(19, -10), SIMD2(-19, -10), SIMD2(-19, 6.5), SIMD2(-36, 6.5)]
            + bay(Self.cassetteX) + [SIMD2(-64, 12)]
        // Round the ring from the left cut to the right one (the front), then back through the chambers.
        var ring: [SIMD2<Float>] = []
        var k = l
        while true { ring.append(front[k]); if k == r { break }; k = (k + 1) % front.count }
        let section = Geo.plate(ring + cut, -31, 16, crease: 30, caps: false)
        try add(section.part { p, _ in Self.outside(p) }.tiled(13), mats.leather)
        try add(section.part { p, _ in !Self.outside(p) }.tiled(16), mats.black)
        // Floor and ceiling of the chambers, painted black.
        for y in [Float(-31.2), 15.6] { try add(Geo.plate(Geo.rounded(134, 29, 11), y, y + 0.6).tiled(16), mats.black) }
        // Lugs for the strap.
        for side in [Float(-1), 1] {
            try add((Geo.turned([(0, 0), (3.2, 0), (3.2, 1.2), (2.2, 2), (0, 2)]) + Geo.box(1.4, 4.5, 4.5, corner: 0.5).moved(0, 3.4, 0))
                .turned(-90 * side, about: SIMD3(0, 0, 1)).moved(68.6 * side, 10, -3), mats.polished)
        }
    }

    /// The base plate from below: the tripod's thread, and the button that lets the sprocket go for rewinding.
    private func base() throws {
        let b = Entity(); b.position.y = -38; b.orientation = simd_quatf(angle: .pi, axis: SIMD3(1, 0, 0)); body.addChild(b)
        try add(Geo.turned([(7.2, -0.2), (7.2, 0.3), (6.8, 0.6), (4.0, 0.6), (3.6, 0.2), (3.5, -2.6), (3.2, -2.8), (3.5, -3), (3.2, -3.3), (0, -3.4)]), mats.steel, to: b)
        try add(Geo.turned([(4.4, -0.2), (4.4, 0.35), (4.1, 0.6), (3.1, 0.6), (2.9, 0.3)]).moved(Self.releaseX, 0, 0), mats.chrome, to: b)
        rewindButton.position = SIMD3(Self.releaseX, 0, 0); b.addChild(rewindButton)
        try add(Geo.turned([(2.75, -2), (2.75, 1.5), (2.5, 1.8), (1.6, 1.62), (0, 1.55)]), mats.polished, to: rewindButton)
        for x in [Float(-58), 58] {
            try add(Geo.turned([(2.2, -0.1), (2.2, 0.12), (1.8, 0.4), (0, 0.5)], segments: 40).moved(x, 0, 0), mats.steel, to: b)
            try add(Geo.box(3.8, 0.1, 0.5, corner: 0.05, edge: 0.02).turned(x, about: SIMD3(0, 1, 0)).moved(x, 0.5, 0), mats.void, to: b)
        }
        let e = Engraving(10, 4); e.text("R", 0, 0, 2.2, grey(0.03), font: "Futura-Medium")
        try add(Geo.label(10, 4).moved(Self.releaseX, 0.03, 8), try RollMaterials.paint(e), to: b)
    }

    private func back() throws {
        door.position = SIMD3(65.2, 0, 12.4)                    // the hinge, on the right
        body.addChild(door)
        let o = Self.slice(Self.skin, at: 12.1, back: true).map { SIMD2($0.x - 65.2, $0.y - 12.4) }
        let slab = Geo.plate(o, -30.9, 15.9, top: 0.3, bottom: 0.3, crease: 30)
        try add(slab.part { p, n in Self.outside(p + SIMD3(65.2, 0, 12.4)) }.tiled(13), mats.leather, to: door)
        try add(slab.part { p, n in !Self.outside(p + SIMD3(65.2, 0, 12.4)) }.tiled(16), mats.black, to: door)
        // The sprung plate that holds the film flat, on its spring, with its runners.
        try add(Geo.box(58, 36, 1, corner: 2, edge: 0.3).moved(-65.2, Self.gateY, -1.9).tiled(20), mats.blackMetal, to: door)
        for y in [Float(-13), 13] { try add(Geo.box(50, 1.2, 0.5, corner: 0.5, edge: 0.15).moved(-65.2, Self.gateY + y, -2.5), mats.steel, to: door) }
        try add(Geo.box(14, 30, 0.6, corner: 1, edge: 0.2).moved(-23, Self.gateY, -0.9), mats.steel, to: door)      // the cassette's… spool-side spring
        // The memo holder: a bright frame that takes the end of the film's box.
        memo.position = SIMD3(-65.2, Self.gateY, 4.15)
        door.addChild(memo)
        let w: Float = 40, h: Float = 29
        for (x, y, bw, bh) in [(Float(0), h / 2, w + 3, Float(2)), (0, -h / 2, w + 3, 2), (-w / 2, 0, 2, h + 2), (w / 2, 0, 2, h + 2)] {
            try add(Geo.box(bw, bh, 1.4, corner: 0.4, edge: 0.35).moved(x, y, 0.5).tiled(9), mats.chrome, to: memo)
        }
        try add(Geo.box(w, h, 0.3, corner: 0.1, edge: 0.05), mats.black, to: memo)
        // Its latch, at the left end.
        try add(Geo.box(3, 12, 1.2, corner: 0.5, edge: 0.3).moved(-129.4, Self.gateY, -0.9), mats.steel, to: door)
    }

    private func inside() throws {
        // The gate: blocks above and under the 36 × 24 opening, four polished runners, the shutter's cloth behind.
        try add(Geo.box(38, 11.5, 16.5, corner: 0.3, edge: 0.2).moved(0, 10.25, -1.75).tiled(16), mats.black)
        try add(Geo.box(38, 11.5, 16.5, corner: 0.3, edge: 0.2).moved(0, -25.25, -1.75).tiled(16), mats.black)
        for (y, z, h) in [(Float(18.6), Float(8.0), Float(1.6)), (-18.6, 8.0, 1.6), (13.6, 7.6, 1.8), (-13.6, 7.6, 1.8)] {
            try add(Geo.box(54, h, 2.4, corner: 0.4, edge: 0.25).moved(-8, Self.gateY + y, z - 0.6), mats.steel)
        }
        curtain.position = SIMD3(0, Self.gateY, 2.5)
        body.addChild(curtain)
        try add(Geo.box(40, 26, 0.4, corner: 0.1, edge: 0.05).tiled(8), mats.cloth, to: curtain)
        try add(Geo.box(1.1, 26, 0.8, corner: 0.3, edge: 0.1).moved(17.6, 0, 0.2), mats.steel, to: curtain)
        // Sprocket: two rings of eight teeth.
        sprocket.position = SIMD3(26.6, Self.gateY, 4.4)
        body.addChild(sprocket)
        try add(Geo.turned([(3.6, -23), (3.6, -16), (4.4, -15.5), (4.4, -12), (3.2, -11.4), (3.2, 11.4), (4.4, 12), (4.4, 15.5), (3.6, 16), (3.6, 23)]), mats.steel, to: sprocket)
        var teeth = Geo()
        for k in 0..<8 { for y in [Float(-13.9), 13.9] { teeth.add(Geo.box(1.5, 1.7, 1.3, corner: 0.4, edge: 0.4).moved(4.8, y, 0).turned(Float(k) * 45, about: SIMD3(0, 1, 0))) } }
        try add(teeth, mats.polished, to: sprocket)
        // Take-up spool: slotted, with a knurled foot.
        spool.position = SIMD3(Self.spoolX, Self.gateY, 0)
        body.addChild(spool)
        try add(Geo.turned([(0, -23), (10.5, -23), (10.5, -20.5), (7.2, -20), (7.2, 20), (10.5, 20.5), (10.5, 23), (0, 23)]), mats.blackMetal, to: spool)
        for k in 0..<3 { try add(Geo.box(1.6, 34, 1.4, corner: 0.6, edge: 0.3).moved(6.9, 0, 0).turned(Float(k) * 120 - 90, about: SIMD3(0, 1, 0)), mats.cloth, to: spool) }
        try add(Geo.plate(Geo.knurled(11.2, teeth: 40, depth: 0.7), -22.8, -20.4, top: 0.2, bottom: 0.2), mats.blackMetal, to: spool)
        // The fork that turns the cassette's spool when rewinding.
        try add(Geo.turned([(0, 11), (3.4, 11), (3.4, 16), (0, 16)]).moved(Self.cassetteX, 0, 0), mats.steel)
    }

    // MARK: top

    private func topPlate() throws {
        let deck = Self.deck
        try add(Geo.plate(Self.outline, 16, deck, top: 1.8, bottom: 0.5, steps: 6).tiled(9), mats.chrome)
        try add(Geo.plate(Geo.rounded(48, 26, 5, x: -12.5, z: 0.4), deck - 0.2, deck + 6, top: 1.5, steps: 6).tiled(9), mats.chrome)
        // Accessory shoe.
        let top = deck + 6
        try add(Geo.box(21, 0.8, 18, corner: 0.8, edge: 0.2).moved(-10, top + 0.3, 1), mats.steel)
        for side in [Float(-1), 1] {
            try add(Geo.box(1.4, 3.4, 18, corner: 0.4, edge: 0.3).moved(-10 + side * 9.9, top + 1.7, 1), mats.chrome)
            try add(Geo.box(3.6, 1, 18, corner: 0.4, edge: 0.3).moved(-10 + side * 8.8, top + 3.2, 1), mats.chrome)
        }
        // The dark round everything that stands on the deck.
        for (k, (x, z, r)) in [(Self.dialX, Float(0), Float(13.5)), (Self.leverX, 0, 11), (Self.cassetteX, 0, 14), (Self.counterX, Self.counterZ, 8.5)].enumerated() {
            try add(Geo.label(r * 2, r * 2).moved(x, deck + 0.03 + Float(k) * 0.02, z), try RollMaterials.shade(0.62, core: 0.6))
        }
        // Slotted screws.
        for (x, z, t) in [(Float(-34.6), Float(-11.6), Float(20)), (31, -11.8, 75), (31, 11.8, 130), (-63.2, 0, 50)] {
            try add(Geo.turned([(1.35, -0.1), (1.35, 0.12), (1.1, 0.3), (0, 0.36)], segments: 32).moved(x, deck, z), mats.steel)
            try add(Geo.box(2.3, 0.1, 0.36, corner: 0.05, edge: 0.02).turned(t, about: SIMD3(0, 1, 0)).moved(x, deck + 0.36, z), mats.void)
        }
        // Eyepiece, at the back on the left.
        let eye = Entity(); eye.position = SIMD3(-25, 23.6, 16.4); eye.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0)); body.addChild(eye)
        try add(Geo.turned([(4.6, 0.6), (5.0, 2.6), (6.4, 2.9), (7.1, 2.2), (7.1, 0), (7.4, -0.2)].reversed()), mats.blackMetal, to: eye)
        try add(Geo.turned([(4.7, 0.5), (0, 0.9)]), mats.glass, to: eye)
        // Front windows: finder, its light, rangefinder.
        for (x, w, h) in [(Float(-24), Float(17), Float(11.5)), (-4, 13, 8), (12, 7, 6)] {
            try add(Geo.box(w, h, 2.4, corner: 0.8, edge: 0.6).moved(x, 24.2, -16.6).tiled(9), mats.chrome)
            try add(Geo.box(w - 3, h - 3, 0.8, corner: 0.3, edge: 0.1).moved(x, 24.2, -17.6), mats.glass)
        }
        // Engravings: the name, the number, the arrows.
        let ink = grey(0.03)
        var e = Engraving(36, 9)
        e.text("SPEKTRA", 0, 1.6, 3.0, ink, font: "Futura-Medium", spread: 0.75); e.text("No. 1012 – 135", 0, -2.6, 1.25, ink, font: "Futura-Medium", spread: 0.2)
        try add(Geo.label(36, 9).turned(90, about: SIMD3(1, 0, 0)).moved(30, 23.4, 16.56), try RollMaterials.paint(e))

        // The film plane's mark.
        e = Engraving(5, 3); e.c.setStrokeColor(ink); e.c.setLineWidth(0.2); e.c.strokeEllipse(in: CGRect(x: -0.8, y: -0.8, width: 1.6, height: 1.6))
        e.c.move(to: CGPoint(x: -1.7, y: 0)); e.c.addLine(to: CGPoint(x: 1.7, y: 0)); e.c.strokePath()
        try add(Geo.label(5, 3).moved(-39.4, deck + 0.05, Self.filmZ), try RollMaterials.paint(e))

        // Shutter speeds.
        shutterDial.position = SIMD3(Self.dialX, deck, 0); body.addChild(shutterDial)
        try add(Geo.plate(Geo.knurled(9.4, teeth: 72, depth: 0.45), 0.8, 5.6, top: 0.35, bottom: 0.3).tiled(9), mats.chrome, to: shutterDial)
        try add(Geo.turned([(8.4, 0), (8.4, 1)]) , mats.black, to: shutterDial)
        try add(Geo.turned([(9.0, 5.55), (8.9, 5.9), (8.6, 6.1), (0, 6.1)]).tiled(9), mats.chrome, to: shutterDial)
        e = Engraving(18, 18, dots: 40)
        for (k, s) in Self.shutters.enumerated() {
            let t = -CGFloat(k) * 360 / CGFloat(Self.shutters.count), a = (90 + t) * .pi / 180
            e.text(s, cos(a) * 6.9, sin(a) * 6.9, 1.55, s == "125" ? rgb(0.62, 0.07, 0.03) : ink, turn: t)
        }
        try add(Geo.label(18, 18).moved(0, 6.14, 0), try RollMaterials.paint(e), to: shutterDial)
        try add(Geo.turned([(1.9, 6.1), (1.9, 6.5), (1.5, 6.8), (0, 6.8)]), mats.polished, to: shutterDial)
        // Index marks on the deck, behind each dial (towards you).
        e = Engraving(3, 3); e.c.setFillColor(ink); e.c.move(to: CGPoint(x: 0, y: 1.1)); e.c.addLine(to: CGPoint(x: 0.8, y: -0.8)); e.c.addLine(to: CGPoint(x: -0.8, y: -0.8)); e.c.fillPath()
        let mark = try RollMaterials.paint(e)
        try add(Geo.label(3, 3).turned(180, about: SIMD3(0, 1, 0)).moved(Self.dialX, deck + 0.05, -11.4), mark)

        // Release, in its collar; the lever turns round it.
        try add(Geo.turned([(7.6, 0), (7.6, 1.0), (7.2, 1.4), (6.4, 1.4)]).moved(Self.leverX, deck, 0).tiled(9), mats.chrome)
        button.position = SIMD3(Self.leverX, deck, 0); body.addChild(button)
        try add(Geo.turned([(3.3, 4.4), (3.3, 6.5), (3.0, 7.0), (2.2, 6.8), (1.0, 6.55), (0, 6.5)]), mats.polished, to: button)
        lever.position = SIMD3(Self.leverX, deck + 1.6, 0); body.addChild(lever)
        try add(Geo.turned([(7.3, 0), (7.3, 2.4), (6.9, 2.8), (4.9, 2.8), (4.6, 3.6), (4.1, 3.6), (3.7, 3.2), (3.7, 1)]).tiled(9), mats.chrome, to: lever)
        try arm()

        // The counter: a disc of numbers under a little dome.
        counter.position = SIMD3(Self.counterX, deck + 0.15, Self.counterZ); body.addChild(counter)
        e = Engraving(12, 12, dots: 60)
        e.c.setFillColor(grey(0.02)); e.c.fillEllipse(in: CGRect(x: -5.9, y: -5.9, width: 11.8, height: 11.8))
        for k in 0..<Self.counts {
            let t = -CGFloat(k) * 360 / CGFloat(Self.counts), a = (90 + t) * .pi / 180, n = k - 1
            let named = k == 0 || n == 1 || (n > 0 && n % 4 == 0)
            if named { e.text(k == 0 ? "S" : "\(n)", cos(a) * 3.8, sin(a) * 3.8, 1.15, k == 0 ? rgb(0.95, 0.36, 0.14) : grey(0.95), turn: t) }
            e.c.setStrokeColor(grey(0.9)); e.c.setLineWidth(0.13)
            e.c.move(to: CGPoint(x: cos(a) * 5.6, y: sin(a) * 5.6)); e.c.addLine(to: CGPoint(x: cos(a) * (named ? 4.85 : 5.15), y: sin(a) * (named ? 4.85 : 5.15))); e.c.strokePath()
        }
        try add(Geo.label(12, 12), try RollMaterials.paint(e), to: counter)
        try add(Geo.turned([(5.6, 0), (6.7, 0), (6.7, 0.5), (6.3, 0.9), (5.7, 0.8), (5.5, 0.2)]).moved(Self.counterX, deck, Self.counterZ), mats.polished)
        try add(Geo.turned([(5.7, 0.7), (4.6, 1.15), (3.0, 1.5), (1.4, 1.68), (0, 1.72)]).moved(Self.counterX, deck, Self.counterZ), mats.clear)
        try add(Geo.label(2, 2).turned(180, about: SIMD3(0, 1, 0)).moved(Self.counterX, deck + 0.05, Self.counterZ - 8), mark)

        // Rewind knob, with a crank that folds into its top.
        rewind.position = SIMD3(Self.cassetteX, deck, 0); body.addChild(rewind)
        try add(Geo.plate(Geo.knurled(9.6, teeth: 60, depth: 0.55), 0.9, 6.2, top: 0.4, bottom: 0.3).tiled(9), mats.chrome, to: rewind)
        try add(Geo.turned([(4, -30), (4, 1)]) , mats.steel, to: rewind)
        try add(Geo.turned([(9.1, 6.15), (9.0, 6.7), (8.5, 6.9), (7.6, 6.9), (7.4, 6.3), (0, 6.3)]).tiled(9), mats.chrome, to: rewind)
        crank.position = SIMD3(-5.4, 6.9, 0); rewind.addChild(crank)
        try add(Geo.plate(Geo.rounded(15.4, 5.2, 2.5, x: 5.2), -0.5, 0.7, top: 0.35, bottom: 0.3).tiled(9), mats.polished, to: crank)
        try add(Geo.turned([(2.1, 0.6), (2.1, 3.2), (1.7, 3.6), (0, 3.6)]).moved(10.2, 0, 0), mats.blackMetal, to: crank)
    }

    /// The wind lever's arm: from the hub along the back edge to the right corner, a dark grip at its end.
    private func arm() throws {
        // Its middle line, as (angle, radius) about the hub: straight out, bending with the camera's corner.
        let spine: [SIMD2<Float>] = (0...14).map { k in let t = Float(k) / 14; return SIMD2(5 + 24.5 * t, 4.2 + 5.2 * t - 4.6 * t * t * t) }
        func strip(_ from: Int, _ to: Int, _ half: (Float) -> Float) -> [SIMD2<Float>] {
            let part = Array(spine[from...to])
            var left: [SIMD2<Float>] = [], right: [SIMD2<Float>] = []
            for k in part.indices {
                let d = simd_normalize(part[min(k + 1, part.count - 1)] - part[max(k - 1, 0)]), n = SIMD2(-d.y, d.x), w = half(Float(from + k) / 14)
                left.append(part[k] + n * w); right.append(part[k] - n * w)
            }
            let end = part[part.count - 1], d = simd_normalize(end - part[part.count - 2]), w = half(Float(to) / 14)
            let cap = to == 14 ? (1...7).map { k -> SIMD2<Float> in let t = Float(k) / 8 * .pi; return end + SIMD2(-d.y, d.x) * w * cos(t) + d * w * sin(t) } : []
            return left + cap + right.reversed()
        }
        try add(Geo.plate(strip(0, 14) { 3.9 - 1.3 * $0 }, 0.5, 2.3, top: 0.4, bottom: 0.4, crease: 40).tiled(9), mats.chrome, to: lever)
        try add(Geo.plate(strip(9, 14) { 4.2 - 1.2 * $0 }, 0.1, 4.6, top: 1.1, bottom: 0.5, crease: 40), mats.blackMetal, to: lever)
    }

    // MARK: table

    /// What it stands on: dark felt that runs out into the black, and the camera's shade on it.
    func table() throws -> Entity {
        let t = Entity(), size: Float = 900
        var m = mats.felt
        let e = Engraving(10, 10, dots: 51.2, ground: grey(0))
        let g = CGGradient(colorsSpace: nil, colors: [grey(1), grey(0.72), grey(0.2), grey(0)] as CFArray, locations: [0, 0.22, 0.6, 1])!
        e.c.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 4.8, options: [])
        // shortcut: the pool of light is painted on; a spot light with a soft shadow if the camera ever moves about the table.
        m.baseColor = .init(tint: tint(rgb(0.40, 0.385, 0.37)), texture: try RollMaterials.texture(e.image()))
        m.normal = .init(); m.specular = 0.0
        try add(Geo.label(size, size).moved(0, -38.6, 0), m, to: t)
        try add(Geo.label(236, 112).moved(0, -38.5, -2), try RollMaterials.shade(0.92, core: 0.42), to: t)
        return t
    }

    // MARK: lens

    private func lens() throws {
        // Built upright (y = away from the body), then laid down: y → −z.
        let l = Entity(); l.position = SIMD3(0, Self.gateY, -16.5); l.orientation = simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)); body.addChild(l)
        try add(Geo.turned([(29, -0.5), (29, 1.6), (28.4, 2.2), (26.5, 2.2), (26.2, 3.4)]).tiled(9), mats.chrome, to: l)
        var dot = Engraving(6, 1.7, dots: 40); dot.c.setFillColor(grey(0.03)); dot.c.fill(CGRect(x: -0.25, y: -0.85, width: 0.5, height: 1.7))
        try add(Geo.band(29.05, 1.7, from: 84, to: 96, segments: 6).moved(0, 0.6, 0), try RollMaterials.paint(dot), to: l)
        dot = Engraving(3, 3, dots: 40); dot.c.setFillColor(grey(0.03)); dot.c.fill(CGRect(x: -0.25, y: -1.1, width: 0.5, height: 2.2))
        try add(Geo.label(3, 3).moved(0, 2.22, 27.4), try RollMaterials.paint(dot), to: l)
        try add(Geo.turned([(24.6, 2), (24.6, 6.6)]), mats.blackMetal, to: l)
        l.addChild(focusRing); l.addChild(apertureRing)
        // Focus: a wide ring of finger grooves, its distances behind it.
        try add(Geo.turned([(24.8, 3.4), (25.4, 3.8), (25.4, 9.6), (24.9, 10)]), mats.blackMetal, to: focusRing)
        let grooves: [SIMD2<Float>] = (0..<240).map { k in
            let t = Float(k) / 240 * 2 * .pi, w = max(0, cos(t * 15)), r = 26.4 - 1.5 * w * w
            return SIMD2(r * cos(t), r * sin(t))
        }
        try add(Geo.plate(grooves, 10.2, 20.6, top: 0.6, bottom: 0.6, crease: 40), mats.blackMetal, to: focusRing)
        let white = grey(0.88), orange = rgb(0.93, 0.45, 0.12)
        var e = Engraving(140, 5.6, dots: 22)
        for (k, s) in ["∞", "10", "5", "3", "2", "1.5", "1.2", "1", "0.8", "0.7"].enumerated() { e.text(s, CGFloat(k) * 9.5 - 42, 0, 2.3, white, font: s == "∞" ? "HelveticaNeue-Bold" : "DINAlternate-Bold") }
        e.text("m", 54, 0, 2.0, orange)
        try add(Geo.band(25.45, 5.6, from: 90 - 158, to: 90 + 158, segments: 120).moved(0, 6.7, 0), try RollMaterials.paint(e), to: focusRing)
        // A bright line with the depth-of-field marks: the index.
        try add(Geo.turned([(24.6, 21), (25.6, 21.2), (25.6, 25.2), (24.6, 25.4)]).tiled(9), mats.chrome, to: l)
        e = Engraving(80, 4, dots: 24)
        e.c.setFillColor(rgb(0.75, 0.1, 0.05)); e.c.fillEllipse(in: CGRect(x: -0.75, y: -0.75, width: 1.5, height: 1.5))
        for (k, s) in ["4", "8", "16"].enumerated() { for d in [CGFloat(-1), 1] { e.text(s, d * (5.5 + CGFloat(k) * 6), 0, 1.7, grey(0.03)) } }
        try add(Geo.band(25.65, 4, from: 90 - 89.4, to: 90 + 89.4, segments: 90).moved(0, 23.2, 0), try RollMaterials.paint(e), to: l)
        // Aperture.
        try add(Geo.plate(Geo.knurled(25.2, teeth: 90, depth: 0.6), 31.6, 35.2, top: 0.3, bottom: 0.3), mats.blackMetal, to: apertureRing)
        try add(Geo.turned([(24.2, 25.8), (24.7, 26.1), (24.7, 31.4), (24.3, 31.7)]), mats.blackMetal, to: apertureRing)
        e = Engraving(136, 5.2, dots: 22)
        for (k, s) in Self.apertures.enumerated() { e.text(s, CGFloat(k - 3) * 8.62, 0, 2.6, white) }       // 20° apart
        try add(Geo.band(24.75, 5.2, from: 90 - 157.4, to: 90 + 157.4, segments: 120).moved(0, 28.8, 0), try RollMaterials.paint(e), to: apertureRing)
        // Front: the filter thread, the name ring, the glass: a clear face over two coated elements, the blades, the dark behind.
        try add(Geo.turned([(23.6, 35.4), (24.4, 35.8), (24.4, 41.6), (24, 42), (22.8, 42), (22.4, 41.6), (22.2, 40.6), (22.4, 40.2), (22.2, 39.8), (22.4, 39.4), (22.3, 38.6), (16.5, 37.2), (16.2, 36.6),
                            (15.6, 35), (15.2, 33.4), (14.4, 33.2), (14, 30.4), (12.8, 30.2), (12.4, 27.4), (11, 27.2), (10.8, 22)]), mats.blackMetal, to: l)
        e = Engraving(46, 46, dots: 24)
        let name = Array("SPEKTRA  28 mm  1:2     Nr 135036")
        for (k, s) in name.enumerated() { let t = -(CGFloat(k) - CGFloat(name.count - 1) / 2) * 8.2, a = (90 + t) * .pi / 180; e.text(String(s), cos(a) * 19.4, sin(a) * 19.4, 1.75, white, turn: t) }
        try add(Geo.label(46, 46).turned(180, about: SIMD3(0, 1, 0)).moved(0, 38.75, 0), try RollMaterials.paint(e), to: l)
        func dome(_ r: Float, _ y: Float, _ high: Float) -> Geo { Geo.turned((0...12).map { let t = 1 - Float($0) / 12; return (r * t, y + high * (1 - t * t)) }, crease: 60) }
        try add(dome(16.2, 36.4, 2.6), mats.clear, to: l)
        try add(dome(14.6, 33.6, 3.2), mats.violet, to: l)
        try add(dome(12.2, 29, 2.2), mats.amber, to: l)
        try add(Geo.turned([(10.9, 21.9), (0, 22)]), mats.void, to: l)
        l.addChild(blades); blades.position.y = 26.4
        try stop(at: 3)
    }

    /// The blades' opening for one of `apertures`.
    func stop(at index: Int) throws {
        let r = 10.6 / pow(2, Float(index) / 2) + 0.15, n = 9
        // A ring whose hole has nine sides; every side is the edge of a blade, each a little over the next.
        var g = Geo()
        for k in 0..<n {
            let a = Float(k) / Float(n) * 2 * .pi, b = a + 2 * .pi / Float(n), far = a + 4 * .pi / Float(n)
            func at(_ r: Float, _ t: Float, _ y: Float) -> SIMD3<Float> { SIMD3(r * cos(t), y, r * sin(t)) }
            let base = UInt32(g.p.count)
            g.p += [at(r, a, 0), at(r, b, 0.12), at(13, b, 0.12), at(13, a, 0), at(13, far, 0.24)]
            let normal = simd_normalize(SIMD3(-cos((a + b) / 2) * 0.12, 1, -sin((a + b) / 2) * 0.12))
            g.n += Array(repeating: normal, count: 5); g.uv += Array(repeating: .zero, count: 5)
            g.i += [base, base + 3, base + 1, base + 1, base + 3, base + 2, base + 1, base + 2, base + 4]
        }
        blades.model = ModelComponent(mesh: try g.mesh(), materials: [mats.blackMetal])
    }

    // MARK: film

    private func loaded() throws {
        cassette.position = SIMD3(Self.cassetteX, Self.gateY, 0); root.addChild(cassette)
        try Self.cassette(in: cassette, mats)
        body.addChild(film)
    }

    /// A 135 cassette, its lips towards +x; `label` as `RollLabel.shell`.
    static func cassette(in parent: Entity, _ mats: RollMaterials, label: CGImage? = nil) throws {
        for (g, m) in [
            (Geo.turned([(0, -21.6), (12.6, -21.6), (12.9, -21.2), (12.9, -20.2), (12.2, -19.6)], segments: 72).tiled(9), mats.brushed),
            (Geo.turned([(12.2, 19.6), (12.9, 20.2), (12.9, 21.2), (12.6, 21.6), (5.6, 21.6), (5.4, 21.2), (0, 21.2)], segments: 72).tiled(9), mats.brushed),
            (Geo.turned([(4.6, 20), (4.6, 23.2), (4.2, 23.5), (3.2, 23.5), (3, 20)]), mats.blackMetal),
            (Geo.turned([(4.6, -20), (4.6, -23.4), (0, -23.4)].reversed()), mats.blackMetal),
            // The felt lips the film comes out of, towards the gate, at the film's plane.
            (Geo.box(6.5, 39.2, 3.4, corner: 0.7, edge: 0.2).moved(11.6, 0, filmZ - 0.1), mats.cloth)] { parent.addChild(ModelEntity(mesh: try g.mesh(), materials: [m])) }
        if let label { try wrap(parent, label) }
    }

    private static func wrap(_ cassette: Entity, _ label: CGImage) throws {
        cassette.findEntity(named: "label")?.removeFromParent()
        var m = RollMaterials.plain(grey(1), metal: 0.25, rough: 0.3)
        m.baseColor = .init(tint: .white, texture: try RollMaterials.texture(label))
        let e = ModelEntity(mesh: try Geo.band(12.25, 39.6, from: 35, to: 395, segments: 96).mesh(), materials: [m]); e.name = "label"
        cassette.addChild(e)
    }

    /// The cassette's label, all the way round, and the end of the box in the memo holder.
    func dress(label: CGImage, box: CGImage) throws {
        try Self.wrap(cassette, label); memo.findEntity(named: "box")?.removeFromParent()
        var m = RollMaterials.plain(grey(1), metal: 0, rough: 0.55)
        m.baseColor = .init(tint: .white, texture: try RollMaterials.texture(box))
        let b = try add(Geo.label(38, 27).turned(90, about: SIMD3(1, 0, 0)).moved(0, 0, 0.45), m, to: memo); b.name = "box"
    }
}
