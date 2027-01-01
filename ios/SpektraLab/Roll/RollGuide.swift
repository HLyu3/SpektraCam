//  RollGuide.swift — the finger that shows a step: where to take hold, the way to go, where to let go. Drawn over the scene
//  from where its parts stand now, after the hand has rested a moment.

import RealityKit
import SwiftUI

@available(iOS 18.0, *)
extension RollStage: RollGuided {
    var busy: Bool { hand != nil || helping != nil }

    var guide: (way: [CGPoint], goal: Bool)? {
        guard let c = camera, !raised else { return nil }
        func at(_ p: SIMD3<Float>) -> CGPoint { onScreen(p).0 }
        func on(_ e: Entity, _ p: SIMD3<Float>) -> CGPoint { at(e.convert(position: p, to: c.root)) }
        func round(_ centre: SIMD3<Float>, _ r: Float, from: Float, by: Float) -> [CGPoint] {
            (0...30).map { k in let a = (from + by * Float(k) / 30) * .pi / 180; return at(centre + SIMD3(cos(a) * r, 0, -sin(a) * r)) }
        }
        let knob = on(c.rewind, SIMD3(0, 6, 0))
        if under { return state.step == .end ? ([on(c.rewindButton, .zero)], false) : nil }
        switch state.step {
        case .openBack, .openToTake, .notCaught: return ([knob, CGPoint(x: knob.x, y: knob.y - 62)], false)
        case .insert: return finished ? nil : ([at(Self.rest), at(Self.home + SIMD3(0, 0, 12))], true)
        case .hook: return ([at(SIMD3(self[.tipX] - 4, RollCamera.gateY - 6, self[.tipZ])), at(SIMD3(47, RollCamera.gateY - 6, 10))], true)
        case .windOpen, .wind, .blank(fire: false): return (round(SIMD3(RollCamera.leverX, RollCamera.deck + 4, 0), 26, from: -10, by: Self.swingAngle), false)
        case .close, .fogging:
            let hinge = c.door.convert(position: SIMD3(0, -5, 0), to: c.root)
            return ((0...20).map { k in let a = (180 + 112 * (1 - Float(k) / 20)) * .pi / 180; return at(hinge + SIMD3(cos(a) * 62, 0, -sin(a) * 62)) }, false)
        case .shoot where state.frame == 1: return ([on(c.body, SIMD3(-25, 23.6, 18))], false)
        case .blank(fire: true), .shoot: return ([on(c.button, SIMD3(0, 5, 0))], false)
        case .crank: return (round(SIMD3(RollCamera.cassetteX, RollCamera.deck + 10, 0), 17, from: 80, by: -330), false)
        case .take: return ([at(Self.home + SIMD3(0, 0, 12)), at(Self.rest)], true)
        case .end: return nil
        }
    }

    /// Longer once winding and firing are known.
    var patience: Double {
        switch state.step { case .wind, .shoot: state.count < 3 ? 1.2 : 6; default: 1.2 }
    }
}

struct RollGuide<Stage: RollGuided>: View {
    let stage: Stage
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation) { _ in
            let now = CACurrentMediaTime()          // held by the canvas: one that holds nothing new is not drawn again
            Canvas { g, _ in
                let rested = now - stage.quiet - stage.patience
                guard rested > 0, !stage.busy, let (way, goal) = stage.guide, let first = way.first, let last = way.last else { return }
                let round = 2.6, t = still ? 1.6 : rested.truncatingRemainder(dividingBy: round)
                g.opacity = min(rested / 0.3, 1)
                let press = way.count == 1
                // 0…0.35 the finger comes down, …1.65 it goes its way, …2.0 it lifts.
                let go = press ? 0 : min(max((t - 0.35) / 1.3, 0), 1), part = go * go * (3 - 2 * go)
                let there = min(t / 0.3, 1) * (1 - min(max((t - 1.75) / 0.35, 0), 1))
                if !press {
                    var line = Path(); line.addLines(way)
                    g.stroke(line, with: .color(.labCream.opacity(0.28)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [1, 7]))
                    g.stroke(line.trimmedPath(from: 0, to: part), with: .color(.labRed.opacity(0.9 * there)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    if goal { g.stroke(Path(ellipseIn: CGRect(x: last.x - 26, y: last.y - 26, width: 52, height: 52)), with: .color(.labCream.opacity(0.75)), style: StrokeStyle(lineWidth: 2, dash: [5, 5])) }
                }
                var line = Path(); line.addLines(way)
                let p = press || part <= 0 ? first : part >= 1 ? last : line.trimmedPath(from: 0, to: part).currentPoint ?? first
                let r = 17 + 9 * (1 - min(t / 0.3, 1))
                let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                g.fill(dot, with: .color(.labCream.opacity(0.38 * there)))
                g.stroke(dot, with: .color(.labCream.opacity(0.95 * there)), lineWidth: 2)
                if press, t > 0.35, t < 1.35 {
                    let out = (t - 0.35), R = 17 + 26 * out
                    g.stroke(Path(ellipseIn: CGRect(x: p.x - R, y: p.y - R, width: 2 * R, height: 2 * R)), with: .color(.labRed.opacity(1 - out)), lineWidth: 2.5)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
