//  RollStage+Eye.swift — the phone's camera behind the film camera's lens: what the finder shows, what its meter and its
//  double image read, and the exposure a press of the release makes. The finder itself is drawn in RollFinder.

import AVFoundation
import SwiftUI

@available(iOS 18.0, *)
extension RollStage {
    /// What the finder says of the rings as they stand.
    enum Advice: Equatable { case none, over, under, focus, good }

    /// Shut on a film that goes on: the phone's camera runs, so the release always has something to take the picture with.
    var shooting: Bool { switch step { case .blank, .wind, .shoot: !under; default: false } }

    var aperture: Double { Double(RollCamera.apertures[stop]) ?? 5.6 }
    private var nearness: Double { RollMeter.nearness(ring: Double(distance)) }

    // MARK: the eye at the finder

    func raise() {
        guard shooting, !raised else { return }
        raised = true; look(); tap(.light, 0.6)
    }

    func lower() {
        guard raised else { return }
        raised = false; look()
    }

    // MARK: the phone's camera

    /// Runs it until the task is cancelled. `next`: the camera page has it now; hands off.
    func runCamera(_ on: Bool, next: Bool) async {
        let camera = CameraController.shared
        guard on else {
            meter = nil; advise()
            upright.stop()
            guard held else { return }
            held = false
            // Off once the last picture is out, page or no page; not when it is this page's again, or the camera page's (which
            // alone listens to the histogram).
            if !next {
                Task {
                    while taking > 0 { try? await Task.sleep(for: .milliseconds(50)) }
                    if !held, camera.onHistogram == nil { camera.onFrame = nil; camera.stop() }
                }
            }
            return
        }
#if DEBUG
        if Self.playing { return }
        if let still = DebugHooks.finder {
            finder.push(still)
            meter = RollMeter(light: 1.0 / 125 * 400 * 1.78 * 1.78 / 31.4, lens: 0.72)
            while !Task.isCancelled { read(); try? await Task.sleep(for: .milliseconds(80)) }
            return
        }
#endif
        held = true
        let finder = finder
        camera.onHistogram = nil; camera.onLevels = nil; camera.onVideoSample = nil; camera.onAudioSample = nil
        camera.onFrame = { finder.push($0) }
        // One frame of the sensor for one frame of film, at the time that is set.
        camera.preferredMP = 12
        camera.setFormat(.raw)
        problem = await camera.start()
        guard !Task.isCancelled, problem == nil else { return }
        if let main = camera.lenses.first(where: { $0.device.deviceType == .builtInWideAngleCamera }) {
            phone = main.millimetres
            camera.use(main.device, zoom: 1)
        }
        camera.setAutoExposure(); camera.setTemperature(nil); camera.setBias(0); camera.recentre()
        upright.start()                                 // which way up the pictures are
        while !Task.isCancelled {
            if let m = await camera.meter() { meter = m }
            read()
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    /// The needle, and how far the double image is apart.
    private func read() {
        guard let m = meter else { return }
        let ev = m.error(seconds: seconds.isFinite ? seconds : 1, stop: aperture, speed: speedOfFilm)
        move(.needle, to: Float(min(max(ev, -3.4), 3.4)), 0.4, 0.75)
        // Along the page, as a share of its picture's width: half a turn of the phone's own lens is plain to see.
        move(.apart, to: Float(min(max((nearness - m.subject) * 0.07, -0.12), 0.12)), 0.18, 1)
        advise()
    }

    private func advise() {
        var now = Advice.none
        if let m = meter {
            let ev = m.error(seconds: seconds.isFinite ? seconds : 1, stop: aperture, speed: speedOfFilm)
            // A little slack once something has been said, or the line changes to and fro at the edge.
            let slack = advice == .over || advice == .under ? 0.8 : 1.2
            if ev > slack { now = .over } else if ev < -slack { now = .under }
            else { now = m.sharp(ring: nearness, stop: aperture, slack: advice == .focus ? 0.8 : 1) ? .good : .focus }
        }
        if now != advice { advice = now }
    }

    // MARK: the picture

    /// Whether the phone can take the next picture at this moment: a ticket for it (`ShutterGate`), or nil. A blank needs none.
    func ticket() -> Int64? {
#if DEBUG
        if Self.playing || DebugHooks.finder != nil { return 0 }
#endif
        guard problem == nil, meter != nil else { return nil }
        return CameraController.shared.gate.take()
    }

    /// The release has gone on frame `n`: the phone takes it as the rings stand now, and the original is put away at once.
    func take(_ n: Int, ticket: Int64) {
#if DEBUG
        if Self.playing { return }
#endif
        guard let model, let m = meter else { return }
        let camera = CameraController.shared, set = seconds, stop = aperture, speed = speedOfFilm, film = film, pressed = Date()
        // In focus as far as that stop goes, the autofocus's own place is as good, and nothing has to move first.
        let moved = !m.sharp(ring: nearness, stop: stop), at = moved ? m.lens(ring: nearness, stop: stop) : m.lens, size = RollMeter.frame(phone: phone)
        shut = nil
        taking += 1
        Task {
            defer { taking -= 1 }
            do {
                let shot: CameraController.Shot
#if DEBUG
                if DebugHooks.finder != nil { shot = CameraController.Shot(data: DebugHooks.finderFile ?? Data(), isRAW: false) } else { shot = try await expose() }
#else
                shot = try await expose()
#endif
                // B: as long as the finger was down. The phone's own exposure ends after a second; the film's goes on in the develop.
                while !set.isFinite, shut == nil { try? await Task.sleep(for: .milliseconds(40)) }
                let open = set.isFinite ? set : max((shut ?? Date()).timeIntervalSince(pressed), 0.03)
                let ev = m.error(seconds: open, stop: stop, speed: speed)
                try await model.keepOnRoll(shot, film: film, frame: n, ev: ev, size: size)
                NSLog("SpektraLab roll: frame %d, %.4f s f/%.1f, %+.1f EV, lens %.2f for %.2f", n, open, stop, ev, at, m.lens)
            } catch {
                NSLog("SpektraLab roll: frame %d lost, %@", n, String(describing: error))
                lost = String(localized: "第 \(n) 张没拍到：\(error.localizedDescription)")
            }
        }
        func expose() async throws -> CameraController.Shot {
            defer { if moved { camera.recentre() }; camera.gate.release(ticket) }
            if moved { await camera.hold(lens: at) }
            return try await camera.capture(.raw, flash: .off, exposure: m.exposure(seconds: set))
        }
    }

    var speedOfFilm: Double { RollMeter.speed(ofFilm: model?.catalog.stock(film)?.name ?? film) }

    /// The roll is out of the camera: its pictures go onto the wall. Also what a visit cut short left behind.
    func empty() {
        if let roll = model?.takeRollOut() { self.roll = roll.id }
    }
}
