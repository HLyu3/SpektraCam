//  RollStage.swift — the film camera in your hands: where the eye is, how every part moves (each on a spring, so a finger
//  can take over at any moment), and the picture's state drawn from `RollState`. What a finger does to it: +Hand.

import CoreMotion
import RealityKit
import SwiftUI

/// A value on its way: x now, `to` where it is going.
struct RollSpring {
    var x: Float = 0, v: Float = 0, to: Float = 0
    var response: Float = 0.3, damping: Float = 1

    var still: Bool { abs(x - to) < 1e-3 && abs(v) < 1e-3 }

    mutating func step(_ dt: Float) {
        guard !still else { x = to; v = 0; return }
        let w = 2 * Float.pi / response
        var left = min(dt, 0.1)
        while left > 0 {
            let h = min(left, 1 / 480)
            v += (-w * w * (x - to) - 2 * damping * w * v) * h
            x += v * h
            left -= h
        }
    }
}

@available(iOS 18.0, *)
@MainActor @Observable
final class RollStage {
    enum Part: Int, CaseIterable {
        case door, knob, unfold, crank, lever, button, dial, aperture, focus, counter, curtain, rewindButton
        case cassetteX, cassetteY, cassetteZ, tipX, tipZ, reach
        case ghost              // the back seen through, 0…1: while rewinding
        case needle, apart      // in the finder: the meter's, in stops, and the double image's two halves
        case tilt, lift, pitch, yaw, distance, lookX, lookY, lookZ, orbitYaw, orbitPitch
    }

    // What the page shows.
    private(set) var step = RollState.Step.openBack
    private(set) var film = RollState().film
    private(set) var length = RollState.trial
    private(set) var frame: Int?
    private(set) var cassetteIn = false
    private(set) var ready = false
    private(set) var failed: String?
    var bubble: String?
    /// A roll has just been taken out, all of it back in its cassette.
    var finished = false
    /// When the hand last did something: the guide waits for a rest.
    @ObservationIgnored var quiet = CACurrentMediaTime()
    /// Turned over: its base is seen, with the rewind button.
    var under = false
    /// The camera is at the eye: the page is its finder (`RollFinder`).
    var raised = false
    var advice = Advice.none
    /// Why the phone's camera cannot be used, and a picture that was not made.
    var problem: String?
    var lost: String?
    /// The roll that has just come out, with pictures on it.
    var roll: FilmRoll.ID?

    @ObservationIgnored var state = RollStage.kept() { didSet { if state != oldValue { publish() } } }
    @ObservationIgnored var springs = Part.allCases.map { _ in RollSpring() }
    @ObservationIgnored let world = Entity()
    @ObservationIgnored let eye = PerspectiveCamera()
    @ObservationIgnored var camera: RollCamera?
    @ObservationIgnored let sounds = RollSounds()
    @ObservationIgnored weak var model: ViewModel?
    /// The phone's own camera: what it last read, its lens in millimetres, whether this page runs it.
    @ObservationIgnored var meter: RollMeter?
    @ObservationIgnored var phone = 24
    @ObservationIgnored var held = false
    /// Pictures on their way from the phone's camera to the film.
    @ObservationIgnored var taking = 0
    @ObservationIgnored let upright = LevelMeter()
    /// The finder draws the scene as it is: the glass knows nothing of the film.
    @ObservationIgnored let finder = { let r = FilmViewfinderRenderer(); r.plain = true; return r }()
    /// The page lies on its side in an upright window.
    @ObservationIgnored var turned = true
    @ObservationIgnored var edges = EdgeInsets()
    /// When the shutter last closed after B.
    @ObservationIgnored var shut: Date?
    @ObservationIgnored var size = CGSize(width: 956, height: 440)
    var speed: Int { get { state.speed } set { state.speed = newValue } }
    var stop: Int { get { state.stop } set { state.stop = newValue } }
    var distance: Float { get { state.distance } set { state.distance = newValue } }
    @ObservationIgnored var hand: Hand?
    @ObservationIgnored var wasLaid: (Float, Float, Float, Bool)?
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var sway = RollSway()
    @ObservationIgnored var helping: Task<Void, Never>?
    @ObservationIgnored var closing: Task<Void, Never>?

    subscript(_ p: Part) -> Float {
        get { springs[p.rawValue].x }
        set { springs[p.rawValue].x = newValue; springs[p.rawValue].to = newValue; springs[p.rawValue].v = 0 }
    }

    func move(_ p: Part, to: Float, _ response: Float? = nil, _ damping: Float? = nil) {
        springs[p.rawValue].to = to
        if let response { springs[p.rawValue].response = response }
        if let damping { springs[p.rawValue].damping = damping }
    }

    // MARK: kept between launches

    private static func kept() -> RollState {
        var s = RollState.saved()
        // A long roll loaded before there was a short one ends at the next wind.
        if !UserDefaults.standard.bool(forKey: "SpektraLab.rollTrial") { UserDefaults.standard.set(true, forKey: "SpektraLab.rollTrial"); s.length = RollState.trial }
        return s
    }

    func publish() {
        if step != state.step { step = state.step; quiet = CACurrentMediaTime() }
        let number = state.number(next: CameraBody.nextFrame)
        if frame != number { frame = number }
        if film != state.film { film = state.film }
        if length != state.length { length = state.length }
        if cassetteIn != state.cassette { cassetteIn = state.cassette }
    }

    func save() {
#if DEBUG
        if Self.play != nil { return }
#endif
        if let d = try? JSONEncoder().encode(state) { UserDefaults.standard.set(d, forKey: RollState.key) }
        model?.readRoll()
    }

    // MARK: building

    func build(label: (String, Int) -> RollLabel) async {
        guard camera == nil else { return }
        let began = Date()
        do {
            let c = try RollCamera()
            let light = try await RollMaterials.studio()
            c.root.addChild(try c.table())
            world.addChild(c.root)
            world.components.set(ImageBasedLightComponent(source: .single(light)))
            world.components.set(ImageBasedLightReceiverComponent(imageBasedLight: world))
            let lamp = DirectionalLight()
            lamp.light.intensity = 1400; lamp.light.color = .init(red: 1, green: 0.96, blue: 0.9, alpha: 1)
            lamp.shadow = DirectionalLightComponent.Shadow(maximumDistance: 8, depthBias: 2)
            lamp.look(at: .zero, from: SIMD3(-1.2, 3, 1.6), relativeTo: nil)
            world.addChild(lamp); world.addChild(eye)
            camera = c
            try dress(label(state.film, state.length)); try c.stop(at: stop)
            publish(); settle()
            sounds.start()
            NSLog("SpektraLab roll: built in %.2f s", -began.timeIntervalSinceNow)
            ready = true
        } catch { failed = error.localizedDescription }
    }

    func dress(_ label: RollLabel) throws {
        guard let camera else { return }
        try camera.dress(label: label.shell(), box: label.boxEnd())
        camera.filmCoats = try RollCamera.filmMaterials(label.base)
        camera.film.children.removeAll(); wasLaid = nil
    }

    /// Another film, or another length: only while none is in the camera.
    func choose(_ film: String, length: Int, _ label: RollLabel) {
        guard !state.cassette else { return }
        state.film = film; state.length = length; finished = false
        try? dress(label)
        self[.cassetteX] = -150                        // the new one is put down beside the camera
        move(.cassetteX, to: Self.rest.x, 0.5, 0.9)
        sounds.play(.put); tap(.light)
    }

    // MARK: where things are

    static let rest = SIMD3<Float>(-98, -15, 34), home = SIMD3<Float>(RollCamera.cassetteX, RollCamera.gateY, 0)
    /// Distance along the threaded film to the spool's slot.
    static let toSpool: Float = 88, turnsPerFrame: Float = 0.62

    /// Everything at once where the state has it (at the start).
    func settle() {
        under = state.step == .end
        arrange()
        self[.crank] = Float(Double(state.pulled) + state.stroke) * Self.turnsPerFrame
        for k in springs.indices { springs[k].x = springs[k].to; springs[k].v = 0 }
    }

    /// Every part to where the state has it.
    func arrange() {
        move(.door, to: state.open ? 112 : 0, 0.42, 0.72)
        move(.knob, to: state.open && (!state.cassette || state.rewound) ? 7 : 0, 0.16, 0.8)
        move(.unfold, to: state.releasing ? 180 : 0, 0.3, 0.85)
        move(.lever, to: 0, 0.2, 0.75)
        move(.dial, to: Float(speed) * 30, 0.12, 0.8)
        move(.aperture, to: Float(3 - stop) * 20, 0.12, 0.8)
        move(.focus, to: focusAngle, 0.08, 1)
        move(.counter, to: counterAngle, 0.16, 0.8)
        move(.rewindButton, to: state.releasing ? 1 : 0, 0.12, 0.8)
        let c = state.cassette ? Self.home : Self.rest
        move(.cassetteX, to: c.x, 0.36, 0.9); move(.cassetteY, to: c.y, 0.32, 0.85); move(.cassetteZ, to: c.z, 0.34, 0.9)
        move(.tipX, to: state.rewound ? -34 : -24, 0.35, 0.9); move(.tipZ, to: 13, 0.35, 0.9)
        move(.reach, to: out, 0.1, 1)
        move(.ghost, to: state.releasing ? 1 : 0, 0.7, 1)
        look()
    }

    /// How far the threaded film reaches: out by frames, and back by the crank's turns.
    var out: Float {
        let back = state.releasing ? min(state.turned / state.turnsBack, 1) : 0
        return Self.toSpool + Float((Double(state.pulled) + (state.hooked ? state.stroke : 0)) * (1 - back)) * RollCamera.frameLength
    }

    /// The counter's wheel: S, 0, 1 … 36, nine degrees each.
    var counterAngle: Float { Float(frame.map { $0 + 1 } ?? state.count) * 9 }

    /// The pictures still on the roll, where the counter does not say so itself: the phone's camera has counted on meanwhile.
    var left: Int? { state.frame.flatMap { $0 == frame ? nil : state.length - $0 + (state.wound ? 1 : 0) } }

    /// The number of the picture being taken; the counter of both cameras goes on.
    func takeNumber() -> Int {
#if DEBUG
        if Self.own != nil { return state.frame ?? 0 }
#endif
        return CameraBody.takeFrame()
    }

    /// A new roll is wound to its first picture: both cameras count from 1.
    func startCounting() {
#if DEBUG
        if Self.own != nil { return }
#endif
        CameraBody.nextFrame = 1; publish()
    }

    /// The film's distance ring: ∞ to 0.7 m over nine places of 21.4°.
    var focusAngle: Float { 94.6 - distance * 9 * 21.4 }

    /// Where the eye goes for what is to be done.
    func look() {
        if raised, under || state.open { raised = false }
        var tilt: Float = 0, lift: Float = 0
        let pose: (Float, Float, Float, SIMD3<Float>)
        if raised { pose = (3, 0, 34, SIMD3(-25, 23.6, 14)) }
        else if under { pose = (22, 0, 330, SIMD3(0, 20, 0)); tilt = -103; lift = 44 }
        else if state.open || (!state.cassette) || state.rewound { pose = (24, -3, 395, SIMD3(1, -10, 4)) }
        else if state.releasing { pose = (34, -9, 300, SIMD3(-14, 3, 0)) }
        else { pose = (56, 0, 355, SIMD3(2, -5, -12)) }
        for (p, v) in [(Part.pitch, pose.0), (.yaw, pose.1), (.distance, pose.2), (.lookX, pose.3.x), (.lookY, pose.3.y), (.lookZ, pose.3.z), (.tilt, tilt), (.lift, lift)] {
            move(p, to: v, 0.75, 0.95)
        }
    }

    // MARK: every frame

    func tick(_ dt: Double) {
        guard let c = camera else { return }
        let t = Float(dt)
#if DEBUG
        if let own = Self.play { count(dt, own) }
#endif
        for k in springs.indices { springs[k].step(t) }
        func turn(_ e: Entity, _ degrees: Float) { e.orientation = simd_quatf(angle: degrees * .pi / 180, axis: SIMD3(0, 1, 0)) }
        turn(c.door, self[.door]); turn(c.lever, self[.lever]); turn(c.shutterDial, self[.dial]); turn(c.apertureRing, self[.aperture])
        turn(c.focusRing, self[.focus]); turn(c.counter, self[.counter]); turn(c.crank, self[.unfold]); turn(c.rewind, self[.crank] * 360)
        c.rewind.position.y = RollCamera.deck + self[.knob]
        c.button.position.y = RollCamera.deck - self[.button] * 1.3
        c.rewindButton.position.y = -self[.rewindButton] * 1.4
        c.curtain.position.x = self[.curtain]
        c.cassette.position = SIMD3(self[.cassetteX], self[.cassetteY], self[.cassetteZ])
        c.body.orientation = simd_quatf(angle: self[.tilt] * .pi / 180, axis: SIMD3(1, 0, 0))
        c.body.position.y = self[.lift]
        turn(c.spool, -(self[.reach] - Self.toSpool) / 8 * 180 / .pi); turn(c.sprocket, -self[.reach] / 4.8 * 180 / .pi)
        // The film and the cassette go with the camera when it is turned over; nothing of them shows then.
        let ghost = self[.ghost]
        if ghost > 0.01 { c.door.components.set(OpacityComponent(opacity: 1 - 0.9 * ghost)) } else if c.door.components.has(OpacityComponent.self) { c.door.components.remove(OpacityComponent.self) }
        c.film.isEnabled = (self[.door] > 1 || ghost > 0.01) && state.cassette && (!state.rewound || self[.tipX] > -30)
        c.cassette.isEnabled = !(state.cassette && (self[.lift] > 0.5 || self[.tilt] < -0.5))
        if c.film.isEnabled {
            let now = (self[.reach], self[.tipX], self[.tipZ], state.hooked)
            if wasLaid.map({ $0 != now }) ?? true {
                wasLaid = now
                if state.hooked { try? c.lay(Self.threaded, reach: now.0) } else {
                    let p = FilmPath.loose(to: SIMD2(now.1, now.2)); try? c.lay(p, reach: p.length)
                }
            }
        }
        if raised {
            let by = CGFloat(self[.apart])
            finder.double = turned ? (CGVector(dx: 0, dy: by), CGSize(width: 0.13, height: 0.14)) : (CGVector(dx: by, dy: 0), CGSize(width: 0.14, height: 0.13))
        }
        if let g = motion.deviceMotion?.gravity { sway.follow(g, t) }
        let (from, at) = eyes
        eye.look(at: at * 0.01, from: from * 0.01, relativeTo: nil)
    }

#if DEBUG
    /// `SPEKTRAFILM_UI_TEST_ROLL=play`: a whole roll of 12 goes through by itself (nothing kept), its frame times logged step by step;
    /// `=shoot`, with `_LIBRARY=scratch`: a roll of 3, its pictures really taken, what came of them in the log.
    static let own = ProcessInfo.processInfo.environment["SPEKTRAFILM_UI_TEST_ROLL"].flatMap { $0 == "play" || $0 == "shoot" && DebugHooks.scratchLibrary != nil ? $0 : nil }
    static var playing: Bool { own == "play" }
    private static let play = own == nil ? nil : Tally()
    private final class Tally { var over = false, step: RollState.Step?, times: [Double] = [], last = CACurrentMediaTime() }
    private func count(_ dt: Double, _ own: Tally) {
        let now = CACurrentMediaTime()
        own.times.append(now - own.last); own.last = now
        guard helping == nil, hand == nil, !own.over else { return }
        if let s = own.step {
            let sorted = own.times.sorted()
            NSLog("SpektraLab roll: %@ %d frames, %.0f a second, slowest %.0f ms", "\(s)", sorted.count, Double(sorted.count) / sorted.reduce(0, +), (sorted.last ?? 0) * 1000)
        } else { state = RollState(); state.length = Self.playing ? 12 : 3; settle() }
        if own.step == .take { own.over = true; if !Self.playing { Task { await DebugHooks.rollDone(model) } }; return }
        own.times = []; own.step = state.step
        if !Self.playing, state.step == .shoot { DebugHooks.setRings(self) }
        help()
    }
#endif

    private static let threaded = FilmPath.threaded()

    /// The eye and what it looks at, in millimetres.
    var eyes: (SIMD3<Float>, SIMD3<Float>) {
        let p = min(max(self[.pitch] + self[.orbitPitch] + sway.by.y, -8), 86) * .pi / 180, y = (self[.yaw] + self[.orbitYaw] + sway.by.x) * .pi / 180
        let at = SIMD3(self[.lookX], self[.lookY], self[.lookZ])
        return (at + SIMD3(sin(y) * cos(p), sin(p), cos(y) * cos(p)) * self[.distance], at)
    }

    static let view: Float = 21           // degrees, upright

    // MARK: the phone's own movement

    func wake() {
        eye.camera.fieldOfViewInDegrees = Self.view
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive, !UIAccessibility.isReduceMotionEnabled else { return }
        motion.deviceMotionUpdateInterval = 1 / 60
        motion.startDeviceMotionUpdates()
        sway.rest()
    }

    func sleep() { motion.stopDeviceMotionUpdates(); sounds.stop(); save() }

    func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle, _ strength: CGFloat = 1) { RollTap.play(style, strength) }
}
