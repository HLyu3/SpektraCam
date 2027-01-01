//  DarkroomStage+Hand.swift — a finger in the darkroom: what it is on, how that follows, where the guide's finger goes, and
//  the same step done for you.

import RealityKit
import SwiftUI

@available(iOS 18.0, *)
extension DarkroomStage {
    enum Grip: Equatable { case reel, lid, beaker(Int), tank, strip, paper, tray }

    struct Hand {
        let grip: Grip, from: CGPoint
        var last: CGPoint
        /// From the finger to the thing's middle, on the plane it is carried in.
        var off = SIMD3<Float>.zero, was = SIMD3<Float>.zero
        var over = false, moved = false
    }

    /// What can be taken now, where it is (mm) and how large.
    private var grips: [(Grip, SIMD3<Float>, Float)] {
        guard let r = room else { return [] }
        switch act {
        case .load: return [(.reel, at(.reelX), 400)]                                      // anywhere: it is dark
        case .lid: return [(.lid, r.tank.position + at(.lidX) + SIMD3(0, 96, 0), 62), (.tank, Darkroom.tankHome + SIMD3(0, 50, 0), 52)]
        case .pour: return flowing || cup != nil ? [] : r.beakers.indices.map { (.beaker($0), r.beakers[$0].home + SIMD3(0, 54, 0), 32) }
        case .work: return flowing || draining ? [] : [(.tank, at(.tankX) + SIMD3(0, 58, 0), 120)]
        case .open: return [(.lid, Darkroom.tankHome + SIMD3(0, 90, 0), 80)]
        case .hang: return [(.strip, Darkroom.tankHome + SIMD3(0, 110, 0), 400)]
        case .carry: return [(.paper, at(.paperX), 96)]
        case .bath(let k): return [(.tray, Darkroom.tray(k), 400)]
        default: return []
        }
    }

    func began(_ p: CGPoint) {
        quiet = CACurrentMediaTime()
        guard hand == nil, helping == nil else { return }
        let s = sight
        let near = grips.map { g -> (Grip, SIMD3<Float>, CGFloat) in
            let (q, k) = s.onScreen(g.1)
            return (g.0, g.1, hypot(q.x - p.x, q.y - p.y) / max(CGFloat(g.2) * k, 30))
        }.min { $0.2 < $1.2 }
        guard let near, near.2 < 1.25 else { return }
        var h = Hand(grip: near.0, from: p, last: p)
        switch near.0 {
        case .beaker(let k):
            guard k == tank.bath else { sounds.play(.blocked); tap(.soft); say(k < tank.bath ? String(localized: "这瓶已经倒过了") : String(localized: "先倒 \(tank.bath + 1) 号瓶")); return }
            let home = room!.beakers[k].home
            cup = k; for (i, q) in [Part.cupX, .cupY, .cupZ].enumerated() { self[q] = home[i] }
            h.was = home; h.off = home - (s.under(p, home, SIMD3(0, 0, 1)) ?? home); tap(.light)
        case .lid: h.was = at(.lidX); h.off = .zero
        case .tank: h.was = at(.tankX); if act == .work { lifted(!rung); tap(.light) }
        case .paper: h.was = at(.paperX); h.off = h.was - (s.under(p, h.was, SIMD3(0, 1, 0)) ?? h.was); move(.paperY, to: 62, 0.25, 0.95); tap(.light); sounds.play(.slip)
        default: break
        }
        hand = h
    }

    func moved(_ p: CGPoint) {
        guard var h = hand else { return }
        quiet = CACurrentMediaTime()
        let dx = Float(p.x - h.last.x), dy = Float(p.y - h.last.y), all = CGPoint(x: p.x - h.from.x, y: p.y - h.from.y)
        h.last = p
        if hypot(all.x, all.y) > 8 { h.moved = true }
        defer { if hand != nil { hand = h } }
        switch h.grip {
        case .reel:
            guard act == .load else { hand = nil; return }
            // To and fro: one way draws the film in, the other lets the reel's grip run back.
            self[.reelTurn] = min(max(self[.reelTurn] + dx * 0.16, -28), 28)
            if dx > 0, h.moved { wind(Double(dx) / Double(size.width) / (1.4 + Double(roll?.length ?? 24) / 14)) }
        case .lid where act == .lid:
            guard h.moved, let q = sight.under(p, Darkroom.tankHome + SIMD3(0, 90, 40), SIMD3(0, 0, 1)) else { return }
            let to = q - Darkroom.tankHome - SIMD3(0, 90, 0)
            move(.lidX, SIMD3(to.x, max(to.y, -40), 40), 0.12, 1)
            if abs(to.x) < 34, to.y > -30 { hand = nil; closeLid() }
        case .lid: if h.moved { hand = nil; openLid() }
        case .beaker(let k):
            guard h.moved, let q = sight.under(p, h.was, SIMD3(0, 0, 1)) else { return }
            let to = q + h.off
            move(.cupX, SIMD3(to.x, max(to.y, 0), h.was.z + 26), 0.1, 1); move(.cupTilt, to: min(max((to.y - 20) * 0.2, 0), 14), 0.3, 1)
            let there = SIMD2(Darkroom.tankHome.x - 104, Darkroom.tankHome.y + 88)
            if to.y > 34, simd_distance(SIMD2(to.x, to.y), there) < 74 || to.x > there.x - 20 { _ = k; hand = nil; helping = Task { await pourIn(); helping = nil } }
        case .tank where act == .work:
            if rung {
                let k = Float(1 / max(sight.onScreen(h.was).1, 0.01)), x = h.was.x + Float(all.x) * k
                move(.tankX, SIMD3(min(max(x, 20), 140), min(max(-Float(all.y) * k, 0) + 24, 96), h.was.z), 0.14, 1)
                if x > h.was.x + 46 { hand = nil; helping = Task { await drain(); helping = nil } }
            } else {
                let q = min(Float(hypot(all.x, all.y)) * 0.95, 172) * (all.x < 0 ? -1 : 1)
                move(.tilt, to: q, 0.14, 1)
                if abs(q) > 112, !h.over { h.over = true; turned() }
                if abs(q) < 45 { h.over = false }
            }
        case .strip:
            guard act == .hang else { hand = nil; return }
            let to = min(max(self[.strip] - dy * 0.62, 0), 240)
            if Int(to / 9) != Int(self[.strip] / 9) { sounds.play(.crank); tap(.light, 0.3) }
            self[.strip] = to
            if to > 168 { hand = nil; hung() }
        case .paper:
            guard case .carry(let k) = act else { hand = nil; return }
            guard h.moved, let q = sight.under(p, h.was + SIMD3(0, 40, 0), SIMD3(0, 1, 0)) else { return }
            let to = q + h.off, t = Darkroom.tray(k)
            move(.paperX, SIMD3(to.x, 62, to.z), 0.1, 1)
            if abs(to.x - t.x) < 74, abs(to.z - t.z) < 80 { hand = nil; dip(k) }
        case .tray:
            move(.rock, to: min(max(Float(all.x) * 0.035, -5), 5), 0.2, 0.8)
            if !h.over, abs(all.x) > 90 { h.over = true; sounds.play(.slosh); tap(.soft, 0.6) }
            if abs(all.x) < 30 { h.over = false }
        default: break
        }
    }

    func ended() {
        guard let h = hand else { return }
        hand = nil; quiet = CACurrentMediaTime()
        switch h.grip {
        case .reel: move(.reelTurn, to: 0, 0.2, 1)
        case .lid: if h.moved { arrange() } else { help() }
        case .beaker(let k):
            guard h.moved else { help(); return }
            move(.cupX, room!.beakers[k].home, 0.3, 0.95); move(.cupTilt, to: 0, 0.2, 1)
            helping = Task { try? await Task.sleep(for: .seconds(0.4)); cup = nil; sounds.play(.glass); helping = nil }
        case .tank:
            if act == .lid { if !h.moved { help() }; return }
            if h.moved { move(.tilt, to: 0, 0.4, 0.95); lifted(false) } else { help() }
        case .strip: if !h.moved { help() } else if self[.strip] < 168 { move(.strip, to: self[.strip], 0.2, 1) }
        case .paper:
            if h.moved { move(.paperX, h.was, 0.35, 0.95) } else { help() }
        case .tray: move(.rock, to: 0, 0.9, 0.35)
        }
    }

    // MARK: done for you

    func help() {
        guard helping == nil, ready, hand == nil else { return }
        helping = Task {
            defer { helping = nil }
            func rest(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            switch act {
            case .load:
                // One swipe to and fro.
                for k in 0..<24 { self[.reelTurn] = Float(k) * 1.1; wind(0.6 / 24 / (1.4 + Double(roll?.length ?? 24) / 14)); await rest(0.022); if act != .load { return } }
                move(.reelTurn, to: 0, 0.25, 1); await rest(0.2)
            case .lid: move(.lidX, SIMD3(0, 60, 20), 0.5, 1); await rest(0.55); closeLid()
            case .pour: await pourIn()
            case .work: if rung { await drain() } else { await turnOver() }
            case .open: openLid()
            case .hang: move(.strip, to: 176, 0.9, 1); await rest(0.9); hung()
            case .carry(let k):
                move(.paperY, to: 62, 0.25, 1); await rest(0.15); let t = Darkroom.tray(k); move(.paperX, SIMD3(t.x, 62, t.z), 0.5, 1); await rest(0.5); dip(k)
            case .expose, .table, .slide, .bath, .print: break
            }
        }
    }

#if DEBUG
    /// `SPEKTRAFILM_UI_TEST_DARKROOM=1` with a scratch library: the first roll's darkroom opens by itself; `=play`: every step is done
    /// for you, one print is made, and the frame times of each step are logged.
    static let own = DebugHooks.scratchLibrary == nil ? nil : ProcessInfo.processInfo.environment["SPEKTRAFILM_UI_TEST_DARKROOM"]

    func play() {
        let now = CACurrentMediaTime()
        tally.times.append(now - tally.last); tally.last = now
        if tally.act != act {
            if let a = tally.act { let t = tally.times.sorted(); NSLog("SpektraLab darkroom: %@ %d frames, %.0f a second, slowest %.0f ms", "\(a)", t.count, Double(t.count) / t.reduce(0, +), (t.last ?? 0) * 1000) }
            tally = Tally(act: act, since: now, last: now)
        }
        guard !busy, now - tally.since > 1.2 else { return }
        switch act {
        case .work: if due || rung { help() }
        case .table: if let s = roll?.left.first, negatives[s.file] != nil, roll?.left.count == roll?.shots.count { choose(s) }
        case .expose: if !exposing { expose() }
        case .print: if now - tally.since > 3 { keep {} }
        case .slide: if print != nil, now - tally.since > 3 { keep {} }
        case .bath: break
        default: help()
        }
    }

    struct Tally { var act: Act?, since = CACurrentMediaTime(), times: [Double] = [], last = CACurrentMediaTime() }
#endif

    // MARK: the guide

    var patience: Double { act == .work ? 0.5 : 1.4 }

    var guide: (way: [CGPoint], goal: Bool)? {
        guard let r = room else { return nil }
        let s = sight
        func on(_ p: SIMD3<Float>) -> CGPoint { s.onScreen(p).0 }
        switch act {
        case .load: let m = on(at(.reelX) + SIMD3(0, 0, 40)); return ([CGPoint(x: m.x - 120, y: m.y), CGPoint(x: m.x + 120, y: m.y)], false)
        case .lid: return ([on(Darkroom.tankHome + Darkroom.lidHome + SIMD3(0, 108, 0)), on(Darkroom.tankHome + SIMD3(0, 104, 0))], true)
        case .pour:
            guard r.beakers.indices.contains(tank.bath) else { return nil }
            return ([on(r.beakers[tank.bath].home + SIMD3(0, 60, 26)), on(Darkroom.tankHome + SIMD3(-60, 140, 0))], true)
        case .work:
            let m = on(Darkroom.tankHome + SIMD3(0, 60, 0))
            if rung { return ([m, on(Darkroom.sink + SIMD3(-40, 80, 0))], true) }
            return due ? ([m, CGPoint(x: m.x + 170, y: m.y)], false) : nil
        case .open: return ([on(Darkroom.tankHome + SIMD3(0, 108, 0))], false)
        case .hang: let m = on(Darkroom.tankHome + SIMD3(0, 110, 0)); return ([m, CGPoint(x: m.x, y: m.y - 150)], false)
        case .carry(let k): return ([on(at(.paperX)), on(Darkroom.tray(k) + SIMD3(0, 20, 0))], true)
        default: return nil
        }
    }
}
