//  ShelfStage.swift — 胶卷架 in your hands: the rolls that are out of the film camera stand on it until one is wanted. One is
//  always picked: it stands a little forward. What stands there is `capture.rolls` without the one 冲印店 has.

import CoreMotion
import RealityKit
import SwiftUI

@available(iOS 18.0, *)
@MainActor @Observable
final class ShelfStage {
    private(set) var ready = false
    private(set) var failed: String?
    private(set) var chosen: FilmRoll.ID?

    @ObservationIgnored weak var model: ViewModel?
    @ObservationIgnored let world = Entity()
    @ObservationIgnored let sounds = RollSounds()
    @ObservationIgnored var size = CGSize(width: 956, height: 440)
    @ObservationIgnored private let eye = PerspectiveCamera()
    @ObservationIgnored private let sun = DirectionalLight()
    @ObservationIgnored private var shelf: RollShelf?
    @ObservationIgnored private var pieces: [Piece] = []
    /// The board's place under the eye, and where the finger took hold of it.
    @ObservationIgnored private var pan = RollSpring(response: 0.45, damping: 1)
    @ObservationIgnored private var held: (from: CGPoint, pan: Float, moved: Bool)?
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var sway = RollSway()

    private final class Piece {
        let id: FilmRoll.ID, roll: Entity, tag: Entity, shade: ModelEntity?
        /// Its place along the board; 0 it stands there, 1 it is the one, more: in the hand.
        var x = RollSpring(response: 0.45, damping: 1), up = RollSpring(response: 0.34, damping: 0.85)
        var going = false, lands = false
        init(_ id: FilmRoll.ID, _ made: (roll: Entity, tag: Entity)) { self.id = id; roll = made.roll; tag = made.tag; shade = made.roll.findEntity(named: "shade") as? ModelEntity }
    }

    var rolls: [FilmRoll] { model?.capture.waiting ?? [] }
    var roll: FilmRoll? { rolls.first { $0.id == chosen } }

    // MARK: building

    /// `new`: the roll that has just come out of the camera; it is put down before one's eyes.
    func build(new: FilmRoll.ID?, was: FilmRoll.ID?) async {
        guard shelf == nil else { return }
        let began = Date()
        do {
            let s = try RollShelf(), light = try await RollMaterials.studio()
            world.addChild(s.root); world.addChild(sun); world.addChild(eye)
            world.components.set(ImageBasedLightComponent(source: .single(light), intensityExponent: 0))
            world.components.set(ImageBasedLightReceiverComponent(imageBasedLight: world))
            sun.light.color = .init(red: 1, green: 0.94, blue: 0.84, alpha: 1); sun.light.intensity = 2800
            sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 16, depthBias: 2)
            sun.look(at: .zero, from: SIMD3(-1.2, 3, 1.6), relativeTo: nil)
            shelf = s; chosen = new ?? was
            arrange()
            for p in pieces { p.x.x = p.x.to; p.up.x = p.up.to }
            pan.x = pan.to
            if let p = pieces.first(where: { $0.id == new }) {
                p.up.x = 8; p.up.to = 8; p.up.response = 0.5; p.lands = true
                Task { try? await Task.sleep(for: .seconds(0.5)); if !p.going { p.up.to = p.id == chosen ? 1 : 0 } }       // once there is light to see it by
            }
            sounds.start()
            NSLog("SpektraLab shelf: %d rolls in %.2f s", pieces.count, -began.timeIntervalSinceNow)
            ready = true
        } catch { failed = error.localizedDescription }
    }

    /// The board as the list has it: what is gone is lifted off, the rest closes up.
    func arrange() {
        guard let shelf, let model else { return }
        let rolls = rolls
        for p in pieces where !p.going && !rolls.contains(where: { $0.id == p.id }) { p.going = true; p.up.to = 11; p.up.response = 0.5; p.up.damping = 1 }
        if !rolls.contains(where: { $0.id == chosen }) { chosen = rolls.last?.id }
        for (k, r) in rolls.enumerated() {
            let x = (Float(k) - Float(rolls.count - 1) / 2) * RollShelf.step
            if let p = pieces.first(where: { $0.id == r.id && !$0.going }) { p.x.to = x; continue }
            guard let stock = model.catalog.stock(r.film) else { continue }
            // shortcut: each roll has its own label texture (~4 MB); one a film when shelves of thirty turn up.
            var item = RollShelf.Item(label: RollLabel(stock, length: r.length).shell(), name: stock.name, line: Self.state(r), day: r.out.formatted(.dateTime.month(.defaultDigits).day()))
            if r.developed {
                let shots = Array(r.shots.prefix(4)), sheet = FilmSheet(stock, FilmProcess(stock))
                if let strip = sheet.strip(shots.map { (model.keptNegative($0)?.cgImage, $0.frame) }, holes: sheet.base, of: 4) { item.film = (strip, FilmSheet.solid(of: 4), 4) }
            }
            // No two put down alike, each the same every time; the lips never before the name.
            let turned = Float(r.id.uuid.0 % 30) - 5
            guard let made = try? shelf.roll(item, turned: turned) else { continue }
            let p = Piece(r.id, made)
            p.x.x = x; p.x.to = x
            shelf.root.addChild(p.roll); shelf.root.addChild(p.tag); pieces.append(p)
        }
        stand()
    }

    /// The tag's second line.
    static func state(_ r: FilmRoll) -> String {
        r.developed ? String(localized: "已印 \(r.shots.count - r.left.count) / \(r.shots.count) 张") : r.tank != nil ? String(localized: "\(r.shots.count) 张 · 冲到一半") : String(localized: "\(r.shots.count) 张 · 未冲")
    }

    private func stand() {
        for p in pieces where !p.going { p.up.to = p.id == chosen ? 1 : 0; p.up.response = 0.34 }
        pan.to = within(pan.to)
        if let p = pieces.first(where: { $0.id == chosen && !$0.going }) {
            let room = max(half - RollShelf.step * 0.7, 0)
            pan.to = within(min(max(pan.to, p.x.to - room), p.x.to + room))
        }
    }

    func choose(_ id: FilmRoll.ID?) {
        guard let id, id != chosen else { return }
        chosen = id; stand()
        sounds.play(.click); RollTap.play(.light)
    }

    /// The one beside it, for VoiceOver.
    func step(_ by: Int) {
        guard let k = rolls.firstIndex(where: { $0.id == chosen }), rolls.indices.contains(k + by) else { return }
        choose(rolls[k + by].id)
    }

    /// Off the shelf and into the hand; then `then`.
    func take(_ then: @escaping () -> Void) {
        guard let p = pieces.first(where: { $0.id == chosen && !$0.going }) else { return }
        p.up.to = 4; p.up.response = 0.45
        sounds.play(.slip); RollTap.play(.medium)
        Task { try? await Task.sleep(for: .seconds(0.3)); then() }
    }

    // MARK: a finger

    private var sight: RollSight { let (from, at) = eyes; return RollSight(from: from, at: at, view: Self.view, size: size) }
    /// Half of what is seen of the board, and how far it can be pushed.
    private var half: Float { Self.distance * tan(Self.view / 2 * .pi / 180) * Float(size.width / max(size.height, 1)) }
    private var most: Float { max(Float(rolls.count) / 2 * RollShelf.step + 18 - half, 0) }
    private func within(_ x: Float) -> Float { min(max(x, -most), most) }

    func moved(_ p: CGPoint, from: CGPoint) {
        if held == nil { held = (from, pan.x, false) }
        guard var h = held else { return }
        if !h.moved, abs(p.x - h.from.x) > 8 { h.moved = true }
        if h.moved, most > 0 {
            let want = h.pan - Float(p.x - h.from.x) / Float(sight.onScreen(SIMD3(pan.x, 20, 0)).1), free = within(want)
            pan.to = free + (want - free) * 0.3; pan.x = pan.to; pan.v = 0
        }
        held = h
    }

    /// True: the picked one was tapped again.
    func ended(_ p: CGPoint, ahead: CGPoint) -> Bool {
        defer { held = nil }
        guard let h = held else { return false }
        if h.moved { pan.to = within(pan.x - Float(ahead.x - p.x) / Float(sight.onScreen(SIMD3(pan.x, 20, 0)).1)); return false }
        let s = sight, hit = pieces.filter { !$0.going }.map { q -> (Piece, CGFloat) in (q, abs(s.onScreen(SIMD3(q.x.x, 20, 10)).0.x - p.x)) }.min { $0.1 < $1.1 }
        let top = s.onScreen(SIMD3(pan.x, 66, 0)).0.y, foot = s.onScreen(SIMD3(pan.x, -18, RollShelf.front)).0.y
        guard let hit, hit.1 < CGFloat(RollShelf.step) / 2 * s.onScreen(SIMD3(pan.x, 20, 0)).1, (top...foot).contains(p.y) else { return false }
        if hit.0.id == chosen { return true }
        choose(hit.0.id)
        return false
    }

    // MARK: every frame

    private static let view: Float = 21, distance: Float = 335

    private var eyes: (SIMD3<Float>, SIMD3<Float>) {
        let p = (11 + sway.by.y * 0.5) * .pi / 180, y = sway.by.x * 0.8 * .pi / 180, at = SIMD3<Float>(pan.x, 15, 0)
        return (at + SIMD3(sin(y) * cos(p), sin(p), cos(y) * cos(p)) * Self.distance, at)
    }

    func tick(_ dt: Double) {
        let t = Float(dt)
        if held?.moved != true { pan.step(t) }
        if let g = motion.deviceMotion?.gravity { sway.follow(g, t) }
        for p in pieces {
            p.x.step(t); p.up.step(t)
            let up = p.up.x, near = min(max(up, 0), 4)
            p.roll.position = SIMD3(p.x.x, max(up, 0) * 7, RollShelf.stands + near * 13)
            // Its shade stays on the board, fainter the higher the roll is held.
            p.shade?.position.y = 0.25 - p.roll.position.y
            if let shade = p.shade { RollMaterials.fade(shade, to: max(1 - p.roll.position.y / 45, 0)) }
            p.tag.position = SIMD3(p.x.x, -7.6, RollShelf.front + 0.3); p.tag.isEnabled = !p.going
            if p.lands, up < 1.3 { p.lands = false; sounds.play(.drop); RollTap.play(.medium) }
        }
        for p in pieces where p.going && p.up.still { p.roll.removeFromParent(); p.tag.removeFromParent() }
        pieces.removeAll { $0.going && $0.up.still }
        let (from, at) = eyes
        eye.look(at: at * 0.01, from: from * 0.01, relativeTo: nil)
    }

    func wake() {
        eye.camera.fieldOfViewInDegrees = Self.view
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1 / 60
        motion.startDeviceMotionUpdates()
        sway.rest()
    }

    func sleep() { motion.stopDeviceMotionUpdates(); sounds.stop() }
}
