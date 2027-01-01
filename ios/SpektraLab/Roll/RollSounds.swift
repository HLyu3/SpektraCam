//  RollSounds.swift — the film camera's noises, made in code: each is a few struck metal parts (tones that ring out) over a
//  burst of noise (two surfaces meeting). Made once, off the main thread; quiet with the phone's silent switch.

import AVFoundation

@MainActor
final class RollSounds {
    enum Noise: CaseIterable { case open, shut, ratchet, wound, back, blocked, detent, click, knob, latch, close, drop, hook, crank, slip, put, pour, slosh, glass, bell }

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var buffers: [Noise: [AVAudioPCMBuffer]] = [:]
    private var next = 0
    static let key = "SpektraLab.rollSound"

    func start() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        if players.isEmpty {
            for _ in 0..<8 { let p = AVAudioPlayerNode(); engine.attach(p); engine.connect(p, to: engine.mainMixerNode, format: format); players.append(p) }
            Task {
                let made = await Task.detached(priority: .userInitiated) { Noise.allCases.map { n in (n, (0..<(n == .ratchet || n == .crank ? 4 : 1)).map { Self.wave(n, UInt64($0) + 1) }) } }.value
                for (n, waves) in made {
                    buffers[n] = waves.compactMap { w in
                        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(w.count)) else { return nil }
                        b.frameLength = b.frameCapacity
                        w.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: w.count) }
                        return b
                    }
                }
            }
        }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        try? engine.start()
    }

    func stop() {
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func play(_ n: Noise) {
        guard UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true, let b = buffers[n]?.randomElement() else { return }
        if !engine.isRunning { try? engine.start() }                 // a call or another app took the output
        guard engine.isRunning else { return }
        let p = players[next]; next = (next + 1) % players.count
        p.scheduleBuffer(b, at: nil, options: .interrupts)
        p.play()
    }

    // MARK: the waves

    /// One blow: when (s), how hard, its ringing tones (Hz, share, seconds to die away) and its noise (share, seconds, how dull 0…1).
    private struct Blow { let at: Double, gain: Double, tones: [(Double, Double, Double)], noise: (Double, Double, Double) }

    nonisolated private static func blows(_ n: Noise) -> [Blow] {
        let small: [(Double, Double, Double)] = [(2650, 0.30, 0.010), (4120, 0.24, 0.007), (6380, 0.14, 0.005)]
        let body: [(Double, Double, Double)] = [(165, 0.55, 0.030), (390, 0.35, 0.020), (1180, 0.2, 0.012)]
        switch n {
        case .open: return [Blow(at: 0, gain: 0.8, tones: body + small, noise: (0.8, 0.006, 0.25)), Blow(at: 0.0065, gain: 0.5, tones: small + [(880, 0.3, 0.018)], noise: (0.5, 0.010, 0.5))]
        case .shut: return [Blow(at: 0, gain: 0.7, tones: [(210, 0.5, 0.024), (520, 0.3, 0.018), (3300, 0.25, 0.009)], noise: (0.7, 0.007, 0.3)), Blow(at: 0.011, gain: 0.28, tones: small, noise: (0.4, 0.012, 0.6))]
        case .ratchet: return [Blow(at: 0, gain: 0.3, tones: [(3150, 0.4, 0.006), (5200, 0.25, 0.004), (900, 0.2, 0.008)], noise: (0.55, 0.003, 0.2))]
        case .wound: return [Blow(at: 0, gain: 0.65, tones: body + small, noise: (0.6, 0.008, 0.35)), Blow(at: 0.018, gain: 0.35, tones: [(1450, 0.5, 0.020)], noise: (0.3, 0.006, 0.4))]
        case .back: return [Blow(at: 0.0, gain: 0.12, tones: [], noise: (0.9, 0.05, 0.75)), Blow(at: 0.085, gain: 0.35, tones: [(720, 0.4, 0.016), (2300, 0.25, 0.010)], noise: (0.5, 0.006, 0.4))]
        case .blocked: return [Blow(at: 0, gain: 0.35, tones: [(240, 0.7, 0.020), (610, 0.3, 0.012)], noise: (0.4, 0.005, 0.7))]
        case .detent: return [Blow(at: 0, gain: 0.45, tones: [(2100, 0.45, 0.008), (4700, 0.25, 0.005), (620, 0.25, 0.012)], noise: (0.55, 0.004, 0.3))]
        case .click: return [Blow(at: 0, gain: 0.32, tones: [(2900, 0.4, 0.006), (1300, 0.3, 0.009)], noise: (0.5, 0.003, 0.35))]
        case .knob: return [Blow(at: 0, gain: 0.5, tones: [(480, 0.5, 0.018), (1750, 0.35, 0.014), (3600, 0.2, 0.008)], noise: (0.5, 0.006, 0.4))]
        case .latch: return [Blow(at: 0, gain: 0.8, tones: [(320, 0.5, 0.030), (1240, 0.4, 0.026), (2780, 0.3, 0.018)], noise: (0.8, 0.008, 0.3)), Blow(at: 0.045, gain: 0.25, tones: [(180, 0.7, 0.05)], noise: (0.3, 0.03, 0.8))]
        case .close: return [Blow(at: 0, gain: 0.95, tones: [(120, 0.8, 0.045), (280, 0.5, 0.030), (940, 0.3, 0.016)], noise: (0.8, 0.012, 0.6)), Blow(at: 0.024, gain: 0.55, tones: [(1500, 0.45, 0.018), (3100, 0.3, 0.012)], noise: (0.5, 0.006, 0.3))]
        case .drop: return [Blow(at: 0, gain: 0.6, tones: [(1020, 0.45, 0.028), (2440, 0.35, 0.022), (4050, 0.2, 0.014)], noise: (0.5, 0.008, 0.5)), Blow(at: 0.05, gain: 0.3, tones: [(1080, 0.4, 0.020), (2500, 0.3, 0.014)], noise: (0.4, 0.005, 0.5))]
        case .hook: return [Blow(at: 0, gain: 0.12, tones: [], noise: (0.8, 0.045, 0.45)), Blow(at: 0.05, gain: 0.4, tones: [(1600, 0.4, 0.010), (3400, 0.3, 0.007)], noise: (0.5, 0.004, 0.3))]
        case .crank: return [Blow(at: 0, gain: 0.16, tones: [(1900, 0.3, 0.005), (760, 0.3, 0.009)], noise: (0.7, 0.007, 0.6))]
        case .slip: return [Blow(at: 0, gain: 0.35, tones: [(540, 0.4, 0.02)], noise: (0.8, 0.012, 0.5)), Blow(at: 0.03, gain: 0.2, tones: [], noise: (0.9, 0.09, 0.55))]
        // Water: many small bubbles, each a short tone of its own over a dull hiss.
        case .pour, .slosh:
            var rng = Seeded(n == .pour ? 41 : 97)
            let long = n == .pour ? 1.7 : 0.42
            return (0..<(n == .pour ? 90 : 26)).map { k in
                let t = Double(k) / (n == .pour ? 90 : 26), swell = sin(.pi * min(t * 1.08 + 0.05, 1))
                return Blow(at: t * long + Double.random(in: 0...0.012, using: &rng), gain: 0.24 * swell, tones: [(Double.random(in: 320...(n == .pour ? 1500 : 760), using: &rng), 0.5, Double.random(in: 0.008...0.022, using: &rng))], noise: (0.5, 0.03, n == .pour ? 0.62 : 0.8))
            }
        case .glass: return [Blow(at: 0, gain: 0.4, tones: [(1480, 0.35, 0.022), (3120, 0.22, 0.014), (410, 0.4, 0.02)], noise: (0.4, 0.008, 0.6))]
        case .bell: return (0..<9).map { Blow(at: Double($0) * 0.07, gain: 0.34, tones: [(2090, 0.5, 0.16), (3480, 0.3, 0.10), (5230, 0.16, 0.05)], noise: (0.2, 0.002, 0.2)) }
        case .put: return [Blow(at: 0.28, gain: 0.4, tones: [(260, 0.6, 0.025), (1050, 0.3, 0.018), (2480, 0.2, 0.012)], noise: (0.45, 0.010, 0.75))]
        }
    }

    nonisolated static func wave(_ n: Noise, _ seed: UInt64) -> [Float] {
        let rate = 44100.0, blows = blows(n)
        let length = blows.map { b in b.at + 7 * max(b.noise.1, b.tones.map(\.2).max() ?? 0) }.max()! + 0.02
        var out = [Double](repeating: 0, count: Int(length * rate)), rng = Seeded(seed &* 977 &+ 13)
        for b in blows {
            let start = Int(b.at * rate), bend = Double.random(in: 0.97...1.03, using: &rng), hard = b.gain * Double.random(in: 0.85...1, using: &rng)
            var dull = 0.0
            for k in start..<out.count {
                let t = Double(k - start) / rate, rise = min(t / 0.0004, 1)
                var v = 0.0
                for (f, a, d) in b.tones { v += a * sin(2 * .pi * f * bend * t) * exp(-t / d) }
                dull += (Double.random(in: -1...1, using: &rng) - dull) * (1 - b.noise.2 * 0.94)
                v += b.noise.0 * dull * (1 + b.noise.2 * 1.6) * exp(-t / b.noise.1)
                out[k] += v * rise * hard
            }
        }
        // A little of the room: two faint, dull returns.
        let dry = out
        for (delay, share) in [(0.0113, 0.10), (0.0237, 0.055)] { let d = Int(delay * rate); for k in d..<out.count { out[k] += dry[k - d] * share } }
        let fade = min(400, out.count)
        for k in 0..<fade { out[out.count - 1 - k] *= Double(k) / Double(fade) }
        return out.map { Float(tanh($0 * 1.1)) }
    }
}
