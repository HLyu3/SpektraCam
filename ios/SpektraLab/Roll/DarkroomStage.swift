//  DarkroomStage.swift — the darkroom in your hands, first half: the state of the bench and how everything on it moves.
//  Developing keeps its state in the roll (`FilmTank`); a print is made in one go. What a finger does: +Hand; the baths and the
//  enlarger at work: +Work.

import CoreMotion
import RealityKit
import SwiftUI

@available(iOS 18.0, *)
@MainActor @Observable
final class DarkroomStage: RollGuided {
    enum Part: Int, CaseIterable {
        case reelX, reelY, reelZ, reelTurn, lidX, lidY, lidZ, lidTurn, cap, tankX, tankY, tankZ, tilt
        case cupX, cupY, cupZ, cupTilt, strip
        case paperX, paperY, paperZ, paperTilt, paperTurn, rock, beam
        case lamp               // 0: dark, or the safelight; 1: the room's
        case pitch, yaw, distance, lookX, lookY, lookZ
    }

    enum Act: Equatable {
        case load, lid, pour, work, open, hang
        /// The strips on the light box; a slide in its mount.
        case table, slide
        /// The negative in the enlarger; the paper on its way to a tray, and in it; the light is on and it is a print.
        case expose, carry(Int), bath(Int), print
    }

    // What the page shows.
    var act = Act.load { didSet { if act != oldValue { quiet = CACurrentMediaTime(); look() } } }
    private(set) var ready = false
    private(set) var failed: String?
    var bubble: String?
    /// What went wrong, or what the bench answers; gone after a while.
    var note: String?
    /// The bath that is in the tank, or next.
    private(set) var tankBath = 0
    /// The tank wants to be turned over; this bath's time is up.
    var due = false
    var rung = false
    /// The strip's pictures, by the shots' files.
    var negatives: [String: UIImage] = [:]
    /// The one in the enlarger, the paper, the enlarger's time in quarters of a stop, and the finished print.
    var shot: RollShot?
    var paper = ""
    var mark = 0
    var print: UIImage?
    var exposing = false
    var keeping = false

    let id: FilmRoll.ID
    @ObservationIgnored weak var model: ViewModel?
    @ObservationIgnored var process = FilmProcess.c41
    @ObservationIgnored var tank = FilmTank() { didSet { if tank.step != oldValue.step || tank.bath != oldValue.bath { save() }; if tankBath != tank.bath { tankBath = tank.bath } } }
    @ObservationIgnored var room: Darkroom?
    @ObservationIgnored var face: PrintFace?
    @ObservationIgnored let world = Entity()
    @ObservationIgnored let eye = PerspectiveCamera()
    @ObservationIgnored let sun = DirectionalLight()
    @ObservationIgnored let sounds = RollSounds()
    @ObservationIgnored var springs = Part.allCases.map { _ in RollSpring() }
    @ObservationIgnored var size = CGSize(width: 956, height: 440)
    @ObservationIgnored var quiet = CACurrentMediaTime()
    @ObservationIgnored var hand: Hand?
    @ObservationIgnored var helping: Task<Void, Never>?
    @ObservationIgnored var developing: Task<Void, Never>?
    /// The beaker in the hand or over the tank; whether something runs, and how far the reel's film was drawn.
    @ObservationIgnored var cup: Int?
    @ObservationIgnored var flowing = false
    @ObservationIgnored var draining = false
    @ObservationIgnored var laid = SIMD2<Float>(-1, -1)
    /// How far the print has come out, and the seconds in this tray.
    @ObservationIgnored var out = 0.0
    @ObservationIgnored var soaked = 0.0
    @ObservationIgnored var negativeFace: TextureResource?
    @ObservationIgnored private var lights: (safe: EnvironmentResource, room: EnvironmentResource)?
    @ObservationIgnored private var lit: Float = -1
    @ObservationIgnored let motion = CMMotionManager()
    @ObservationIgnored private var sway = RollSway()
    @ObservationIgnored var shaken = 0.0
    @ObservationIgnored var bell = 0.0
    @ObservationIgnored private var time: Float = 0

#if DEBUG
    @ObservationIgnored var tally = Tally()
#endif

    init(_ id: FilmRoll.ID) { self.id = id }

    var roll: FilmRoll? { model?.capture.rolls.first { $0.id == id } }
    var stock: Stock? { roll.flatMap { model?.catalog.stock($0.film) } }
    var slide: Bool { process == .e6 }
    /// A picture taken upright lies on its side on the film and on the easel; the finished print is turned to be looked at.
    var upright: Bool { print.map { $0.size.width < $0.size.height } ?? false }
    var busy: Bool { hand != nil || helping != nil || flowing }

    subscript(_ p: Part) -> Float {
        get { springs[p.rawValue].x }
        set { springs[p.rawValue].x = newValue; springs[p.rawValue].to = newValue; springs[p.rawValue].v = 0 }
    }

    func move(_ p: Part, to: Float, _ response: Float? = nil, _ damping: Float? = nil) {
        springs[p.rawValue].to = to
        if let response { springs[p.rawValue].response = response }
        if let damping { springs[p.rawValue].damping = damping }
    }

    func move(_ x: Part, _ to: SIMD3<Float>, _ response: Float, _ damping: Float = 0.9) {
        for k in 0..<3 { move(Part(rawValue: x.rawValue + k)!, to: to[k], response, damping) }
    }

    func at(_ x: Part) -> SIMD3<Float> { SIMD3(self[x], self[Part(rawValue: x.rawValue + 1)!], self[Part(rawValue: x.rawValue + 2)!]) }

    // MARK: building

    func build() async {
        guard room == nil, let roll, let stock else { return }
        let began = Date()
        process = FilmProcess(stock)
        paper = model?.paper(for: roll.film) ?? ""
        tank = roll.tank ?? FilmTank()
        do {
            let r = try Darkroom(), label = RollLabel(stock, length: roll.length)
            try r.buildTank(process.baths.map(Self.label), film: label.base, shell: label.shell())
            try r.buildTrays(process == .silver ? [String(localized: "显影"), String(localized: "停显"), String(localized: "定影")] : [String(localized: "彩显"), String(localized: "漂定"), String(localized: "水洗")], silver: process == .silver)
            face = try PrintFace(); r.face(face!.texture)
            lights = (try await RollMaterials.safelight(process == .silver ? rgb(1, 0.09, 0.03) : rgb(1, 0.42, 0.10)), try await RollMaterials.studio())
            world.addChild(r.root); world.addChild(sun); world.addChild(eye)
            world.components.set(ImageBasedLightReceiverComponent(imageBasedLight: world))
            sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 16, depthBias: 2)
            sun.look(at: .zero, from: SIMD3(-1.2, 3, 1.6), relativeTo: nil)
            room = r
            act = roll.developed ? .table : Self.act(tank.step)
            settle()
            sounds.start()
            if roll.developed || tank.bath > 0 { bringNegatives() }
            NSLog("SpektraLab darkroom: built in %.2f s", -began.timeIntervalSinceNow)
            ready = true
        } catch { failed = error.localizedDescription }
    }

    static func act(_ s: FilmTank.Step) -> Act {
        switch s { case .load: .load; case .lid: .lid; case .pour: .pour; case .work: .work; case .open: .open; case .hang: .hang; case .done: .table }
    }

    private static func label(_ b: FilmProcess.Bath) -> Darkroom.Label {
        switch b.liquid {
        case .developer: .init(name: String(localized: "显影"), colour: rgb(0.66, 0.60, 0.50), body: 0.34)
        case .colour: .init(name: String(localized: "彩显"), colour: rgb(0.72, 0.40, 0.25), body: 0.55)
        case .stop: .init(name: String(localized: "停显"), colour: rgb(0.95, 0.74, 0.12), body: 0.5)
        case .fix: .init(name: String(localized: "定影"), colour: rgb(0.74, 0.78, 0.80), body: 0.2)
        case .blix: .init(name: String(localized: "漂定"), colour: rgb(0.30, 0.07, 0.035), body: 0.95)
        case .water: .init(name: String(localized: "清水"), colour: rgb(0.70, 0.80, 0.86), body: 0.18)
        }
    }

    func save() {
        guard room != nil, let roll, !roll.developed, roll.tank != tank else { return }
        model?.change(id) { $0.tank = tank }
    }

    // MARK: where things are

    static let inTank = Darkroom.tankHome + SIMD3<Float>(0, 26, 0), held = Darkroom.tankHome + SIMD3<Float>(0, 34, 62)
    /// The cap beside the tank while something is poured.
    static let capAside = Darkroom.tankHome + SIMD3<Float>(-6, -102, 82)
    /// The reel lying on the tank's mouth, on its side: the film comes off its front, upwards.
    static let reelUp: Float = 130
    static let spout = Darkroom.tankHome + SIMD3<Float>(-16, 146, 0), funnel = Darkroom.tankHome + SIMD3<Float>(0, 92, 0)

    /// Everything at once where the state has it.
    func settle() {
        arrange(); look()
        for k in springs.indices { springs[k].x = springs[k].to; springs[k].v = 0 }
    }

    func arrange() {
        let s = tank.step
        move(.reelX, s == .load ? Darkroom.reelHome : s == .hang ? Darkroom.tankHome + SIMD3(0, Self.reelUp, 0) : Self.inTank, 0.5)
        let on = s != .load && s != .lid && s != .hang
        move(.lidX, on ? .zero : Darkroom.lidHome, 0.45); move(.lidTurn, to: on ? 0 : 120, 0.6, 1)
        move(.cap, to: s == .pour ? 1 : 0, 0.42, 0.9)
        move(.tankX, Darkroom.tankHome, 0.4); move(.tilt, to: 0, 0.42, 0.9)
        if cup == nil { move(.cupTilt, to: 0, 0.3, 1) }
        move(.strip, to: 0, 0.4, 1)
    }

    /// Where the eye goes for what is to be done, and the lamps.
    func look() {
        let pose: (Float, Float, SIMD3<Float>)
        var light: Float = 1
        switch act {
        case .load: pose = (32, 440, SIMD3(6, 26, 52)); light = 0
        case .lid: pose = (28, 600, SIMD3(-10, 40, 44)); light = 0
        case .pour: pose = (18, 740, SIMD3(6, 88, 0))
        case .work: pose = rung ? (22, 700, SIMD3(84, 74, 0)) : (19, 640, SIMD3(76, 74, 6))
        case .open: pose = (24, 560, SIMD3(20, 74, 10))
        case .hang: pose = (9, 700, SIMD3(42, 152, 0))
        case .table, .slide: pose = (20, 700, SIMD3(4, 90, 0))
        case .expose: pose = (62, 520, SIMD3(0, 12, 6)); light = 0
        case .carry(let k): pose = (50, k == 0 ? 860 : 800, (Darkroom.tray(k) + (k == 0 ? Darkroom.easel : Darkroom.tray(k - 1))) / 2 + SIMD3(0, 10, 8)); light = 0
        case .bath(let k): pose = (56, 520, Darkroom.tray(k) + SIMD3(0, 14, -4)); light = 0
        case .print: pose = (68, upright ? 590 : 400, Darkroom.tray(2) + SIMD3(0, 70, 6))
        }
        move(.pitch, to: pose.0, 0.85, 1); move(.yaw, to: 0, 0.85, 1); move(.distance, to: pose.1, 0.85, 1); move(.lookX, pose.2, 0.85, 1)
        move(.lamp, to: light, light == 1 ? 0.25 : 0.7, 1)
    }

    static let view: Float = 21

    private var eyes: (SIMD3<Float>, SIMD3<Float>) {
        let p = min(max(self[.pitch] + sway.by.y * 0.7, 2), 86) * .pi / 180, y = (self[.yaw] + sway.by.x * 0.7) * .pi / 180
        let at = at(.lookX)
        return (at + SIMD3(sin(y) * cos(p), sin(p), cos(y) * cos(p)) * self[.distance], at)
    }

    var sight: RollSight { let (from, at) = eyes; return RollSight(from: from, at: at, view: Self.view, size: size) }

    // MARK: every frame

    func tick(_ dt: Double) {
        guard let r = room else { return }
        let t = Float(dt)
        time += t
        for k in springs.indices { springs[k].step(t) }
        if let g = motion.deviceMotion?.gravity { sway.follow(g, t) }
        let wet = switch act { case .expose, .carry, .bath, .print: false; default: true }
        if r.wet.isEnabled != wet { r.wet.isEnabled = wet; r.dry.isEnabled = !wet; lit = -1 }
        if wet { bench(r) } else { trays(r, t) }
        work(dt)
        light(wet)
#if DEBUG
        if Self.own == "play" { play() }
#endif
        let (from, at) = eyes
        eye.look(at: at * 0.01, from: from * 0.01, relativeTo: nil)
    }

    private func around(_ axis: SIMD3<Float>, _ degrees: Float) -> simd_quatf { simd_quatf(angle: degrees * .pi / 180, axis: axis) }

    private func bench(_ r: Darkroom) {
        let s = tank.step, y = SIMD3<Float>(0, 1, 0)
        // The tank turns over about its middle, and is lifted for it.
        let over = around(SIMD3(0, 0, 1), -self[.tilt]), middle = SIMD3<Float>(0, 54, 0), half = sin(self[.tilt] * .pi / 360)
        r.tank.orientation = over
        r.tank.position = at(.tankX) + SIMD3(0, 34 * half * half + 16 * abs(sin(self[.tilt] * .pi / 180)), 0) + middle - over.act(middle)
        r.lid.position = at(.lidX); r.lid.orientation = around(y, self[.lidTurn])
        let c = self[.cap]
        if c < 0.001 { r.cap.transform = .identity } else {
            let on = r.tank.position + over.act(at(.lidX)), p = on + (Self.capAside - on) * c + SIMD3(0, sin(c * .pi) * 70, 0)
            r.cap.setPosition(p, relativeTo: r.root); r.cap.setOrientation(simd_slerp(over, simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), c), relativeTo: r.root)
        }
        let off = act == .hang
        r.reel.isEnabled = s == .load || s == .lid || off
        r.reel.position = at(.reelX); r.reel.orientation = around(y, self[.reelTurn])
        if off {
            let up = min(max((r.reel.position.y - Darkroom.tankHome.y - 62) / 50, 0), 1)
            r.reel.orientation = around(SIMD3(0, 0, 1), 90 * up) * around(y, self[.strip] / 41 * 180 / .pi)
        }
        r.cassette.isEnabled = s == .load; r.tail.isEnabled = s == .load
        let share = off ? max(1 - self[.strip] / 210, 0) : Float(tank.wound), now = SIMD2(share, s == .load ? 1 : 0)
        if r.reel.isEnabled, abs(now.x - laid.x) > 0.004 || now.y != laid.y { laid = now; try? r.wind(share, tail: s == .load) }
        // The hands: whole turns of the seconds' for minutes.
        r.minute.orientation = around(SIMD3(0, 0, 1), -Float(tank.clock) * 30); r.second.orientation = around(SIMD3(0, 0, 1), -Float(tank.clock.truncatingRemainder(dividingBy: 1)) * 360)
        for (k, b) in r.beakers.enumerated() {
            let used = k < tank.bath || k == tank.bath && s != .pour && s != .load && s != .lid
            if k == cup {
                let q = self[.cupTilt], turn = around(SIMD3(0, 0, 1), -q)
                b.root.position = at(.cupX); b.root.orientation = turn
                // What it still holds at this slant; its surface stays level.
                let level = used ? 0 : min(Self.full, max((102.6 - 25.3 * tan(min(q, 88) * .pi / 180)) / 98, 0))
                try? r.fill(b, level: level, tilt: q * .pi / 180)
            } else { b.root.position = b.home; b.root.orientation = around(y, 0); try? r.fill(b, level: used ? 0 : Self.full) }
        }
        if flowing, let k = cup {
            try? r.pour(r.beakers[k].root.position + r.beakers[k].root.orientation.act(SIMD3(36, 107, 0)), to: Self.funnel, r.beakers[k].tint)
        } else if draining {
            try? r.pour(r.tank.position + over.act(SIMD3(48, 104, 0)), to: Darkroom.sink + SIMD3(0, 4, 0), r.beakers[tank.bath].tint, thick: 1.3)
        } else { try? r.pour(nil, to: .zero, nil) }
        r.layShadows()
        r.strip.isEnabled = off && self[.strip] > 1
        r.strip.position = Darkroom.tankHome + SIMD3(0, Self.reelUp + self[.strip] - r.stripLong, 41.6)
    }

    static let full: Float = 0.8

    private func trays(_ r: Darkroom, _ dt: Float) {
        r.drift(time)
        // The tray that is worked in is rocked, and the paper with it.
        let rock = around(SIMD3(0, 0, 1), self[.rock])
        for (k, t) in r.trays.enumerated() { t.orientation = act == .bath(k) ? rock : around(SIMD3(0, 0, 1), 0) }
        r.paper.position = at(.paperX)
        r.paper.orientation = act == .print ? around(SIMD3(1, 0, 0), self[.paperTilt]) * around(SIMD3(0, 1, 0), self[.paperTurn]) : { if case .bath = act { return rock }; return around(SIMD3(1, 0, 0), 0) }()
        let shown = switch act { case .expose: exposing; default: true }
        if r.paper.isEnabled != shown { r.paper.isEnabled = shown }
        r.project(negativeFace, light: act == .expose ? self[.beam] : 0)
        face?.show(out)
    }

    private func light(_ wet: Bool) {
        let on = self[.lamp]
        guard abs(on - lit) > 0.002, let lights else { return }
        lit = on
        // On the tank's side it ought to be pitch dark; it is night here, dim and blue, or nobody sees what the hands do. The trays have their safelight.
        let dark: Float = wet ? -0.45 : process == .silver ? 0.3 : -0.4
        world.components.set(ImageBasedLightComponent(source: wet ? .single(lights.room) : .blend(lights.safe, lights.room, on), intensityExponent: dark * (1 - on)))
        let safe = process == .silver ? SIMD3<Float>(1, 0.10, 0.04) : SIMD3(1, 0.5, 0.16), day = SIMD3<Float>(1, 0.96, 0.9), c = simd_mix(wet ? SIMD3(0.64, 0.8, 1) : safe, day, SIMD3(repeating: on))
        sun.light.color = .init(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        sun.light.intensity = (wet ? 700 : process == .silver ? 620 : 420) * (1 - on) + 1400 * on
    }

    // MARK: the phone's own movement

    func wake() {
        eye.camera.fieldOfViewInDegrees = Self.view
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1 / 60
        motion.startDeviceMotionUpdates()
        sway.rest()
    }

    func sleep() { motion.stopDeviceMotionUpdates(); sounds.stop(); save() }

    func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle, _ strength: CGFloat = 1) { RollTap.play(style, strength) }

    func say(_ s: String) {
        note = s
        Task { try? await Task.sleep(for: .seconds(4)); if note == s { note = nil } }
    }
}
