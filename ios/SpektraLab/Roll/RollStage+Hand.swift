//  RollStage+Hand.swift — a finger on the film camera: which part it is on, how the part follows, what the mechanism
//  answers. The same strokes done for you: `help`.

import RealityKit
import SwiftUI

@available(iOS 18.0, *)
extension RollStage {
    enum Grip { case lever, button, dial, aperture, focus, knob, crank, door, cassette, leader, rewindButton, eyepiece, around }

    /// A finger that is down.
    struct Hand {
        let grip: Grip, from: CGPoint
        var last: CGPoint
        var angle: Float = 0            // turned since it came down
        var round: Float = 0            // the same, as the finger went round the hub
        var was: Float = 0              // the value it began with
        var tick = 0, done = false
        var turned = false              // the finger has moved
    }

    // MARK: the screen and the camera

    private var sight: RollSight { let (from, at) = eyes; return RollSight(from: from, at: at, view: Self.view, size: size) }

    func onScreen(_ p: SIMD3<Float>) -> (CGPoint, CGFloat) { sight.onScreen(p) }

    func under(_ at: CGPoint, _ p: SIMD3<Float>, _ n: SIMD3<Float>) -> SIMD3<Float>? { sight.under(at, p, n) }

    private func place(_ part: Entity, _ local: SIMD3<Float> = .zero) -> SIMD3<Float> {
        guard let root = camera?.root else { return .zero }
        return part.convert(position: local, to: root)
    }

    /// What can be taken hold of now, where it is and how large (mm).
    var grips: [(Grip, SIMD3<Float>, Float)] {
        guard let c = camera else { return [] }
        if under { return [(.rewindButton, place(c.rewindButton), 9)] }
        var g: [(Grip, SIMD3<Float>, Float)] = [
            (.lever, place(c.lever, SIMD3(24, 3, 4)), 10), (.lever, place(c.lever, SIMD3(14, 2, 6)), 7), (.button, place(c.button, SIMD3(0, 6, 0)), 7),
            (.dial, place(c.shutterDial, SIMD3(0, 5, 0)), 10),
            (.aperture, SIMD3(0, RollCamera.gateY + 24, -48), 15), (.focus, SIMD3(0, RollCamera.gateY + 24, -30), 12),
            (state.releasing ? .crank : .knob, place(c.rewind, SIMD3(0, 6, 0)), state.releasing ? 22 : 11)]
        if shooting { g.append((.eyepiece, place(c.body, SIMD3(-25, 23.6, 18)), 8)) }
        if state.open {
            if state.cassette, !state.hooked, !state.rewound { g.append((.leader, SIMD3(self[.tipX] - 8, RollCamera.gateY - 6, self[.tipZ]), 20)) }
            if !state.cassette || !state.hooked { g.append((.cassette, place(c.cassette), 20)) }
        }
        return g
    }

    func grip(at p: CGPoint) -> Grip {
        if raised { return FinderPlaces(size, edges).grip(at: p) }
        let near = grips.map { (g, at, r) -> (Grip, CGFloat) in
            let (q, k) = onScreen(at)
            return (g, hypot(q.x - p.x, q.y - p.y) / max(CGFloat(r) * k, 26))
        }.min { $0.1 < $1.1 }
        if let near, near.1 <= 1 { return near.0 }
        // The open back wherever it is taken, and the room beside it: its far end lies along the phone's own bottom edge.
        if state.open, !under, let c = camera, p.x > onScreen(place(c.door)).0.x - 12 { return .door }
        return .around
    }

    /// The angle (degrees) of `at` about a part's axis on the top plate, seen from above, against the clock.
    private func angle(_ at: CGPoint, about axis: SIMD2<Float>, y: Float) -> Float? {
        guard let q = under(at, SIMD3(0, y, 0), SIMD3(0, 1, 0)) else { return nil }
        let d = SIMD2(q.x, q.z) - axis
        return simd_length(d) > 4 ? atan2(-d.y, d.x) * 180 / .pi : nil
    }

    // MARK: down, along, up

    func began(_ p: CGPoint) {
        guard helping == nil, ready else { return }
        let g = grip(at: p)
        quiet = CACurrentMediaTime()
        hand = Hand(grip: g, from: p, last: p)
        switch g {
        case .button: press()
        case .lever: hand?.was = Float(state.stroke)
        case .dial: hand?.was = Float(speed); say(.dial)
        case .aperture: hand?.was = Float(stop); say(.aperture)
        case .focus: hand?.was = distance; say(.focus)
        case .rewindButton: letGo()
        case .cassette: hand?.was = state.cassette ? 1 : 0; tap(.light, 0.7)
        default: break
        }
    }

    func moved(_ p: CGPoint) {
        guard var h = hand else { return }
        let dx = Float(p.x - h.from.x), dy = Float(p.y - h.from.y)
        if hypot(dx, dy) > 5 { h.turned = true }
        defer { if hand != nil { h.last = p; hand = h } }
        switch h.grip {
        case .lever:
            let hub = SIMD2(RollCamera.leverX, 0), y = RollCamera.deck + 4
            if let a = angle(p, about: hub, y: y), let b = angle(h.last, about: hub, y: y) { h.round += Self.short(a - b) }
            // Seen from low down its arc is a sliver: there a push is enough. From above the lever stays under the
            // finger, and a finger that goes straight on takes it along slowly.
            h.angle = max(self[.pitch] < 40 ? 0 : h.round, hypot(dx, dy) * (self[.pitch] < 40 ? 1.1 : 0.36))
            swing(&h)
        case .crank:
            let hub = SIMD2(RollCamera.cassetteX, 0), y = RollCamera.deck + 10
            guard let a = angle(p, about: hub, y: y), let b = angle(h.last, about: hub, y: y) else { return }
            crank(by: -Self.short(a - b) / 360)
        case .dial:
            let now = min(max(Int((h.was + (raised ? -dy / 34 : dx / 24)).rounded()), 0), RollCamera.shutters.count - 1)
            if now != speed { speed = now; move(.dial, to: Float(now) * 30, 0.12, 0.7); sounds.play(.detent); tap(.rigid, 0.6); say(.dial) }
        case .aperture:
            let now = min(max(Int((h.was - (raised ? dy / 34 : dx / 30)).rounded()), 0), RollCamera.apertures.count - 1)
            if now != stop {
                stop = now; move(.aperture, to: Float(3 - now) * 20, 0.12, 0.7); try? camera?.stop(at: now)
                sounds.play(.click); tap(.light, 0.7); say(.aperture)
            }
        case .focus:
            distance = min(max(h.was + (raised ? dx : -dx) / 320, 0), 1)         // at the eye the double image goes with the finger
            move(.focus, to: focusAngle, 0.08, 1); say(.focus)
        case .knob:
            let up = min(max(-dy / 7, 0), 7)
            if !h.done { self[.knob] = max(up, springs[Part.knob.rawValue].to) }
            if up >= 7, !h.done, !state.open { h.done = true; openBack() }
            if state.open, dy > 14, !h.done { h.done = true; move(.knob, to: 0, 0.12, 0.8); sounds.play(.knob); tap(.medium) }
        case .door:
            guard !h.done else { return }
            self[.door] = min(max(112 + dx * 0.55, 0), 112)
            if self[.door] < 30 { h.done = true; close() }
        case .cassette:
            guard h.turned, let q = under(p, SIMD3(0, 0, 40), SIMD3(0, 0, 1)) else { return }
            if !h.done { h.done = true; if state.cassette { takeOut() } }
            for (part, v) in [(Part.cassetteX, q.x), (.cassetteY, max(q.y, Self.rest.y)), (.cassetteZ, 40)] { move(part, to: v, 0.1, 1) }
        case .leader:
            guard let q = under(p, SIMD3(0, RollCamera.gateY - 6, 15), SIMD3(0, 0, 1)) else { return }
            let x = min(max(q.x, -28), 47)
            move(.tipX, to: x, 0.07, 1); move(.tipZ, to: x > 34 ? 9.4 : 15, 0.12, 1)
            if x > 43, !h.done { h.done = true; hookUp(); hand = nil }
        case .around where !raised:
            move(.orbitYaw, to: -dx * 0.42, 0.12, 1); move(.orbitPitch, to: dy * 0.28, 0.12, 1)
        case .button, .rewindButton, .eyepiece, .around: break
        }
    }

    func ended() {
        guard let h = hand else { return }
        hand = nil
        quiet = CACurrentMediaTime()
        bubble = nil
        switch h.grip {
        case .lever:
            move(.lever, to: 0, 0.2, 0.7)
            if h.angle > 12 { sounds.play(.back) }
            if state.step == .end, !under { toBase(after: 0.35) }
        case .crank where state.rewound: arrange()               // the finger was still going round when the leader slipped
        case .button: liftButton()
        case .eyepiece where !h.turned: raise()
        case .knob where !state.open: move(.knob, to: 0, 0.12, 0.7)
        case .door where !h.done:
            let next = state.step == .close || state.step == .fogging
            if h.turned ? self[.door] < 100 : next { close() } else { move(.door, to: 112, 0.35, 0.8) }
        case .cassette where !h.turned: state.cassette ? takeOut() : putIn()
        case .cassette:
            // Drawn out of the camera it goes onto the table, however short the pull.
            if h.was == 0, hypot(springs[Part.cassetteX.rawValue].to - Self.home.x, springs[Part.cassetteY.rawValue].to - Self.home.y) < 26 { putIn() } else { arrange() }
        case .leader: arrange()
        case .around:
            move(.orbitYaw, to: 0, 0.7, 0.9); move(.orbitPitch, to: 0, 0.7, 0.9)
        default: break
        }
        save()
    }

    private static func short(_ a: Float) -> Float { a - 360 * (a / 360).rounded() }

    // MARK: what happens

    /// How far a whole stroke of the lever goes, degrees.
    static let swingAngle: Float = 116

    private func swing(_ h: inout Hand) {
        let way = min(max(h.angle / Self.swingAngle, 0), 1)
        if h.done { self[.lever] = max(way, 0) * Self.swingAngle; return }
        // A stroke given up half way is gone on with, as on the cameras that wind in several.
        let before = state.stroke, result = state.wind(to: Double(min(h.was + way, 1)))
        switch result {
        case .locked:
            self[.lever] = 5 * way / (way + 0.25)
            if way > 0.1, h.tick == 0 { h.tick = 1; sounds.play(.blocked); tap(.soft) }
        case .stuck:
            self[.lever] = min(way, 0.45 + 0.03 * way) * Self.swingAngle
            if h.tick != -1 { h.tick = -1; sounds.play(.blocked); tap(.heavy) }
            reel()
            if way > 0.5 { h.done = true }                       // over onto its base once the finger is lifted
        case .moving:
            self[.lever] = way * Self.swingAngle
            let k = Int(way * 14)
            if k > h.tick { h.tick = k; sounds.play(.ratchet); tap(.light, 0.45) }
            if state.stroke != before { reel() }
        case .done:
            self[.lever] = way * Self.swingAngle
            h.done = true
            reel(); sounds.play(.wound); tap(.rigid)
            if state.frame == 1 { startCounting() }
            move(.counter, to: counterAngle, 0.16, 0.7)
            move(.curtain, to: 0, 0.05, 1)
            arrangeRewind()
        }
    }

    /// The film, its spool and the knob over the cassette go with the lever.
    private func reel() {
        guard state.hooked else { return }
        let way = Float(Double(state.pulled) + state.stroke)
        move(.reach, to: Self.toSpool + way * RollCamera.frameLength, 0.09, 1)
        move(.crank, to: way * Self.turnsPerFrame, 0.09, 1)
    }

    private func arrangeRewind() {
        move(.unfold, to: state.releasing ? 180 : 0, 0.3, 0.85); move(.rewindButton, to: state.releasing ? 1 : 0, 0.12, 0.8)
    }

    func press() {
        // Without the phone's camera the release holds too: the frame is not wasted.
        var ticket: Int64?
        let taking = state.wound && state.frame != nil
        if taking { ticket = self.ticket(); if ticket == nil { bubble = problem ?? String(localized: "相机还没准备好") } }
        guard state.wound, !taking || ticket != nil else { move(.button, to: 0.35, 0.06, 1); sounds.play(.blocked); tap(.soft, 0.7); return }
        move(.button, to: 1, 0.05, 1)
        let number = ticket.map { _ in takeNumber() }
        _ = state.release()
        if let ticket, let number { take(number, ticket: ticket) }
        sounds.play(.open); tap(.rigid)
        move(.curtain, to: 38, 0.03, 1)
        closing?.cancel()
        let s = seconds
        guard s.isFinite else { return }                     // B: until the finger is lifted
        closing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(s, 0.022)))
            if !Task.isCancelled { self?.closeShutter() }
        }
    }

    func liftButton() {
        move(.button, to: 0, 0.09, 0.8)
        if !seconds.isFinite, springs[Part.curtain.rawValue].to > 0 { closeShutter() }
    }

    private func closeShutter() { shut = Date(); move(.curtain, to: 0, 0.03, 1); sounds.play(.shut); tap(.light, 0.8) }

    /// The speed set, in seconds; B is without end.
    var seconds: Double { speed == RollCamera.shutters.count - 1 ? .infinity : 1 / (Double(RollCamera.shutters[speed]) ?? 125) }

    func openBack() {
        if !state.open, state.hooked, state.pulled > 1 { model?.fogRoll() }        // light on the film that is out
        state.openBack()
        sounds.play(.latch); tap(.heavy)
        arrange()
        move(.knob, to: 7, 0.1, 0.8)
    }

    func close() {
        guard state.open else { return }
        state.close()
        arrange()
        move(.door, to: 0, 0.3, 1)
        Task { try? await Task.sleep(for: .seconds(0.2)); sounds.play(.close); tap(.heavy) }
        save()
    }

    func putIn() {
        guard state.insert() else { arrange(); return }
        finished = false
        self[.tipX] = -30; self[.tipZ] = 11
        arrange()
        Task { try? await Task.sleep(for: .seconds(0.2)); sounds.play(.drop); tap(.medium); try? await Task.sleep(for: .seconds(0.25)); sounds.play(.knob); tap(.rigid, 0.8) }
    }

    func takeOut() {
        let whole = state.rewound
        guard state.take() else { return }
        finished = whole
        save(); empty()
        arrange(); sounds.play(.knob); tap(.medium)
    }

    func hookUp() {
        guard state.hook() else { return }
        self[.reach] = Self.toSpool
        arrange(); sounds.play(.hook); tap(.rigid)
    }

    /// Over onto its lens, or back: to rewind before the end, too.
    func turnOver() {
        guard hand == nil, helping == nil else { return }
        under.toggle(); look()
    }

    private func toBase(after s: Double) {
        Task { try? await Task.sleep(for: .seconds(s)); if state.step == .end, hand == nil, !under { under = true; look() } }
    }

    func letGo() {
        state.pressRewind()
        move(.rewindButton, to: 1, 0.08, 0.9); sounds.play(.knob); tap(.rigid)
        Task { try? await Task.sleep(for: .seconds(0.45)); under = false; arrange() }
    }

    private func crank(by turns: Float) {
        let before = self[.crank]
        switch state.crank(by: Double(turns)) {
        case .blocked:
            move(.crank, to: before, 0.1, 0.5)
            if turns > 0.004 { sounds.play(.blocked); tap(.soft, 0.6) }
        case .turning:
            guard turns > 0 || !state.hooked else { return }
            self[.crank] = before - turns
            move(.reach, to: out, 0.12, 1)
            if Int(before * 12) != Int(self[.crank] * 12) { sounds.play(.crank); tap(.light, 0.35) }
        case .free:
            self[.crank] = before - turns
            sounds.play(.slip); tap(.medium)
            // The leader lets go of the spool and is drawn in through the slot, before one's eyes; then the back is closed again.
            self[.tipX] = 44; self[.tipZ] = 10
            move(.tipX, to: -34, 0.9, 1)
            Task { try? await Task.sleep(for: .seconds(1.3)); if hand == nil { arrange() } }
        }
    }

    private func say(_ g: Grip) {
        switch g {
        case .dial:
            let s = RollCamera.shutters[speed]
            bubble = s == "B" ? "B" : s == "1" ? "1 s" : "1/\(s)"
        case .aperture: bubble = "f/" + RollCamera.apertures[stop]
        case .focus:
            let m = 1 / RollMeter.nearness(ring: Double(distance))
            bubble = m > 60 ? "∞" : String(format: m < 3 ? "%.1f m" : "%.0f m", m)
        default: break
        }
    }

    // MARK: done for you

    /// The next step, shown: for a first time, and for anyone who cannot drag.
    func help() {
        guard helping == nil, ready else { return }
        if under, state.step != .end { turnOver(); return }
        helping = Task {
            defer { helping = nil; save() }
            func rest(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            switch state.step {
            case .openBack, .openToTake: move(.knob, to: 7, 0.4, 0.9); await rest(0.45); openBack()
            case .insert:
                move(.cassetteY, to: 6, 0.5, 0.9); move(.cassetteZ, to: 42, 0.5, 0.9); await rest(0.4)
                move(.cassetteX, to: Self.home.x, 0.55, 0.95); await rest(0.55); putIn()
            case .hook: move(.tipZ, to: 15, 0.3, 1); move(.tipX, to: 45, 0.9, 1); await rest(0.85); move(.tipZ, to: 9.4, 0.2, 1); await rest(0.2); hookUp()
            case .windOpen, .wind, .blank(fire: false): await stroke(); if state.step == .end { under = true; look() }
            case .shoot where !raised: raise()
            case .blank(fire: true), .shoot: press(); await rest(0.16); liftButton()
            case .close, .fogging, .notCaught: if state.open { close() } else { move(.knob, to: 7, 0.4, 0.9); await rest(0.45); openBack() }
            case .end:
                if !under { under = true; look(); await rest(0.9) }
                letGo(); await rest(0.6)
            case .crank:
                while state.releasing, !Task.isCancelled { crank(by: 0.03); await rest(1 / 60) }
                await rest(1.4)
            case .take:
                move(.cassetteZ, to: 46, 0.8, 1); await rest(0.65)
                move(.cassetteX, to: Self.rest.x, 0.9, 1); move(.cassetteY, to: 0, 0.9, 1); await rest(0.75); takeOut()
            }
        }
    }

    private func stroke() async {
        var h = Hand(grip: .lever, from: .zero, last: .zero)
        h.was = Float(state.stroke); h.turned = true
        for k in 0...26 {
            let t = Float(k) / 26
            h.angle = Self.swingAngle * t * t * (3 - 2 * t)
            swing(&h)
            if state.atEnd, h.done { break }
            try? await Task.sleep(for: .seconds(1 / 60))
        }
        try? await Task.sleep(for: .seconds(0.08))
        move(.lever, to: 0, 0.22, 0.7); sounds.play(.back)
        try? await Task.sleep(for: .seconds(0.2))
    }
}
