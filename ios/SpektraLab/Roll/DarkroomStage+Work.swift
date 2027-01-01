//  DarkroomStage+Work.swift — what happens on the darkroom's bench: the baths and their clock, the strip, the enlarger, the
//  trays, and the print's way onto the wall.

import RealityKit
import SwiftUI

@available(iOS 18.0, *)
extension DarkroomStage {
    private func rest(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    /// Every frame: the clock, the bell, the paper in its tray.
    func work(_ dt: Double) {
        if act == .work, !flowing, !draining {
            tank.tick(dt, process)
            let ready = tank.ready(process), over = tank.bath == 0 ? tank.clock - process.baths[0].minutes : 0
            let b = Self.time(tank.clock) + " / " + Self.time(process.baths[tank.bath].minutes)
            if bubble != b { bubble = b }
            if ready != rung { rung = ready; look() }
            let wants = !ready && tank.turns < tank.due(process)
            if due != wants { due = wants; if wants { quiet = CACurrentMediaTime() } }
            if ready, CACurrentMediaTime() - bell > (over > 0 ? 3 : 4) { bell = CACurrentMediaTime(); sounds.play(.bell); tap(.heavy) }
            // Shaken, the phone turns the tank over.
            if let a = motion.deviceMotion?.userAcceleration, !busy, !ready, a.x * a.x + a.y * a.y + a.z * a.z > 1.1, CACurrentMediaTime() - shaken > 0.8 {
                shaken = CACurrentMediaTime(); helping = Task { await turnOver(); helping = nil }
            }
        } else if act != .expose, bubble != nil { bubble = nil }
        if case .bath(let k) = act, soaked < Self.soak(k), k > 0 || print != nil {
            soaked += dt
            if k == 0 { out = min(soaked / Self.soak(0), 1) }
            if soaked >= Self.soak(k) { tap(.light); lift(k) }
        }
    }

    static func time(_ minutes: Double) -> String { let s = Int((minutes * 60).rounded(.down)); return String(format: "%d:%02d", s / 60, s % 60) }

    /// Seconds in each tray.
    static func soak(_ k: Int) -> Double { [8, 2.4, 2.8][k] }

    // MARK: the film

    /// The film goes onto the reel by this much of its length.
    func wind(_ share: Double) {
        let before = tank.wound
        tank.wind(by: share)
        if Int(before * 40) != Int(tank.wound * 40) { sounds.play(.ratchet); tap(.light, 0.4) }
        if tank.step == .lid {
            tap(.medium); sounds.play(.hook)
            act = .lid
            Task { move(.reelY, to: 150, 0.35, 1); await rest(0.3); arrange(); await rest(0.4); sounds.play(.put) }
        }
    }

    func closeLid() {
        guard tank.step == .lid else { return }
        tank.close()
        move(.lidX, SIMD3(0, 26, 0), 0.3)
        Task {
            await rest(0.3); move(.lidX, .zero, 0.25); move(.lidTurn, to: 0, 0.5, 1); sounds.play(.crank); await rest(0.45)
            sounds.play(.knob); tap(.rigid)
            await rest(0.15); sounds.play(.click); act = .pour; arrange()                    // and the light goes on
        }
    }

    /// The bath's beaker over the funnel until it is empty.
    func pourIn() async {
        guard tank.step == .pour, let r = room, !flowing else { return }
        let k = tank.bath
        if cup != k { cup = k; for (i, p) in [Part.cupX, .cupY, .cupZ].enumerated() { self[p] = r.beakers[k].home[i] } }
        hand = nil
        // Held so that the spout stays over the funnel however far it is tipped.
        func hold(_ q: Float) -> SIMD3<Float> { let a = -q * .pi / 180; return Self.spout - SIMD3(36 * cos(a) - 107 * sin(a), 36 * sin(a) + 107 * cos(a), 0) }
        move(.cupTilt, to: 28, 0.45, 1); move(.cupX, hold(28), 0.45, 1); await rest(0.5)
        flowing = true; sounds.play(.pour)
        let began = CACurrentMediaTime()
        while true {
            let t = Float((CACurrentMediaTime() - began) / 1.9)
            // The surface sinks at an even pace.
            let level = max(Self.full * (1 - t), 0), q = min(max(atan((102.6 - 98 * level) / 25.3) * 180 / .pi, 28), 87), p = hold(q)
            self[.cupTilt] = q; self[.cupX] = p.x; self[.cupY] = p.y; self[.cupZ] = p.z
            if t >= 1 || Task.isCancelled { break }
            if Int(t * 12) % 3 == 0 { tap(.soft, 0.25) }
            await rest(0.012)
        }
        flowing = false
        rung = false; due = false
        tank.pour(); act = .work
        move(.cupTilt, to: 0, 0.4, 1); move(.cupX, r.beakers[k].home + SIMD3(0, 50, 0), 0.4, 1); arrange(); await rest(0.4)
        move(.cupX, r.beakers[k].home, 0.25, 1); sounds.play(.click); await rest(0.3)
        cup = nil; sounds.play(.glass); tap(.light)
    }

    func turnOver() async {
        guard act == .work, !rung else { return }
        lifted(true)
        move(.tilt, to: 165, 0.45, 0.95); await rest(0.42); turned()
        move(.tilt, to: 0, 0.45, 0.95); await rest(0.42); lifted(false)
    }

    /// Off the bench, towards you: turned over there it is clear of the beakers.
    func lifted(_ on: Bool) { move(.tankX, Darkroom.tankHome + (on ? SIMD3(0, 34, 62) : .zero), 0.28, 1) }

    func turned() { tank.turn(); sounds.play(.slosh); tap(.medium, 0.8) }

    /// Over the sink, and out with it.
    func drain() async {
        guard act == .work, tank.ready(process), !draining else { return }
        hand = nil
        move(.cap, to: 1, 0.3, 1)
        let at = Darkroom.sink + SIMD3(-92, 92, -10)
        move(.tankX, at, 0.45, 1); await rest(0.42)
        move(.tilt, to: 118, 0.5, 1); await rest(0.3)
        draining = true; sounds.play(.pour)
        for _ in 0..<12 { await rest(0.13); tap(.soft, 0.3) }
        draining = false
        let first = tank.bath == 0
        guard tank.empty(process) else { return }
        rung = false; due = false; bubble = nil
        act = Self.act(tank.step)
        arrange()
        if first {
            // From here on the pictures on it are what they will be.
            if tank.push >= 1.5 { say(String(localized: "显影过头了 \(Int(tank.push.rounded())) 档：反差大、颗粒粗，照片也偏亮")) }
            else if tank.push > 0.4 { say(String(localized: "显影稍微过头了：反差会大一点")) }
            else if tank.push < -0.2 { say(String(localized: "翻得少了，显影不太足：照片会灰一点、暗一点")) }
            bringNegatives()
        }
        await rest(0.3); sounds.play(.put)
    }

    func openLid() {
        guard tank.step == .open else { return }
        tank.open()
        sounds.play(.crank); move(.lidTurn, to: 120, 0.45, 1); move(.lidY, to: 34, 0.4, 1)
        Task { await rest(0.42); act = .hang; arrange(); hangUp(); await rest(0.4); sounds.play(.put); tap(.light) }
    }

    /// The strip that is pulled off the reel, as far as its pictures are there.
    func hangUp() {
        guard let roll, let stock, let room else { return }
        let shots = Array(roll.shots.prefix(5)), sheet = FilmSheet(stock, process)
        let pictures = negatives
        if let cg = sheet.strip(shots.map { (pictures[$0.file]?.cgImage, $0.frame) }, holes: grey(0.02), of: 5) { try? room.hang(cg, frames: 5) }
    }

    /// The film is off the reel: cut, and onto the light box.
    func hung() {
        guard tank.step == .hang else { return }
        tank.hang()
        model?.change(id) { $0.push = tank.push; $0.tank = nil }
        move(.strip, to: (room?.stripLong ?? 190) + 60, 0.7, 1)
        sounds.play(.hook); tap(.rigid)
        Task { await rest(0.8); act = .table; bringNegatives() }
    }

    /// The strip's pictures, one after another.
    func bringNegatives() {
        guard developing == nil else { return }
        developing = Task {
            defer { developing = nil }
            for turn in 0..<20 {
                guard var roll else { return }
                if !roll.developed { roll.push = tank.push }
                for s in roll.shots where negatives[s.file] == nil {
                    if Task.isCancelled { return }
                    if let p = await model?.negative(of: s, in: roll) { negatives[s.file] = p; if act == .hang { hangUp() } }
                }
                if roll.shots.allSatisfy({ negatives[$0.file] != nil }) { return }
                await rest(min(Double(turn + 1), 4))                                                 // the engine was at something else
            }
        }
    }

    // MARK: the print

    /// One of the strip's pictures into the enlarger, or out of the strip into a mount.
    func choose(_ s: RollShot) {
        guard let picture = negatives[s.file] else { return }
        shot = s; mark = 0; print = nil; out = 0
        if slide {
            act = .slide
            Task { print = try? await finished(longEdge: 1600) }
            return
        }
        negativeFace = picture.cgImage.flatMap { try? RollMaterials.texture($0).resource }
        face?.expose(nil)
        exposing = false
        self[.beam] = 0; act = .expose
        for p in [Part.pitch, .distance, .lookX, .lookY, .lookZ, .lamp] { self[p] = springs[p.rawValue].to }    // behind the light box
        move(.beam, to: 0.85, 0.4, 1); sounds.play(.click)
    }

    private func finished(longEdge: Int) async throws -> UIImage {
        guard let model, let roll, let shot else { throw CancellationError() }
        return try await model.picture(of: shot, model.look(of: shot, in: roll, paper: slide ? nil : paper, mark: mark), longEdge: longEdge)
    }

    /// The paper on the easel, the lamp on for its time.
    func expose() {
        guard act == .expose, !exposing, helping == nil, let shot else { return }
        helping = Task {
            defer { helping = nil }
            move(.beam, to: 0, 0.12, 1); sounds.play(.click); await rest(0.25)
            face?.expose(nil); out = 0
            let onEasel = SIMD3<Float>(0, Darkroom.onEasel, 0)
            self[.paperX] = -330; self[.paperY] = 60; self[.paperZ] = 40; self[.rock] = 0
            exposing = true; move(.paperX, onEasel, 0.45, 0.95); await rest(0.25); sounds.play(.slip); await rest(0.45)
            sounds.play(.click); move(.beam, to: 1, 0.08, 1)
            let seconds = FilmRoll.seconds(at: mark), began = CACurrentMediaTime(), pace = 0.42
            var last = -1
            while true {
                let left = seconds - (CACurrentMediaTime() - began) / pace
                if left <= 0 || Task.isCancelled { break }
                let n = Int(left.rounded(.up)); if n != last { last = n; bubble = String(localized: "\(n) 秒"); sounds.play(.click); tap(.light, 0.4) }
                await rest(0.02)
            }
            move(.beam, to: 0, 0.06, 1); sounds.play(.knob); tap(.rigid); bubble = nil
            Task {
                do {
                    let p = try await finished(longEdge: 1200)
                    guard self.shot == shot else { return }
                    print = p; face?.expose(p.cgImage)
                } catch { NSLog("SpektraLab darkroom: no print, %@", error.localizedDescription); say(String(localized: "这张没有印成，再曝光一次")); back() }
            }
            await rest(0.35)
            act = .carry(0)
        }
    }

    /// Back to the enlarger with the same negative.
    func back() { exposing = false; print = nil; out = 0; soaked = 0; face?.expose(nil); act = .expose; move(.beam, to: 0.85, 0.4, 1) }

    func toTable() { act = .table; shot = nil; print = nil; out = 0; soaked = 0; exposing = false; bubble = nil }

    /// Into tray `k`.
    func dip(_ k: Int) {
        guard act == .carry(k) else { return }
        soaked = 0; act = .bath(k)
        move(.paperX, Darkroom.tray(k) + SIMD3(0, Darkroom.inTray, 0), 0.35, 0.9)
        Task { await rest(0.12); sounds.play(.slosh); tap(.soft); move(.rock, to: 4, 0.3, 0.5); await rest(0.3); move(.rock, to: 0, 0.9, 0.35) }
    }

    /// Out of tray `k`: on to the next, or under the light.
    private func lift(_ k: Int) {
        move(.rock, to: 0, 0.3, 1)
        if k < 2 { act = .carry(k + 1); return }
        out = 1
        self[.paperTilt] = 0; self[.paperTurn] = 0
        act = .print; sounds.play(.click)
        move(.paperX, Darkroom.tray(2) + SIMD3(0, 76, 6), 0.6, 0.95); move(.paperTilt, to: 14, 0.6, 1); if upright { move(.paperTurn, to: -90, 0.7, 0.95) }
    }

    /// The print onto the wall. Then the strip again, or nothing is left on it.
    func keep(_ done: @escaping () -> Void) {
        guard let model, let roll, let shot, !keeping else { return }
        keeping = true
        Task {
            defer { keeping = false }
            guard await model.keepPrint(of: shot, in: roll, model.look(of: shot, in: roll, paper: slide ? nil : paper, mark: mark)) else { say(String(localized: "没能存进底片页，再试一次")); return }
            sounds.play(.put); tap(.medium)
            if self.roll?.left.isEmpty == true { model.putAway(id); done() } else { toTable() }
        }
    }
}
