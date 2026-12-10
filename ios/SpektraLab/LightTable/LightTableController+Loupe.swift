//  LightTableController+Loupe.swift — Actual Size (1:1), the loupe leaning in, the immersive lens and the lamp.
//  Split out of LightTableController.swift (2026-12-03).

import CoreGraphics
import CoreText
import Foundation
import Metal
import Observation
import QuartzCore
import UIKit

@MainActor
extension LightTableController {
    // MARK: Actual Size (1:1), the window's

    /// The screen the table is on, in points a millimetre (`ActualSize.pointsPerMM`), told by the
    /// view as it is laid out. Gone (another screen, a model not in the table): Actual Size is left.
    func setPointsPerMM(_ value: Double?) {
        guard value != pointsPerMM else { return }
        pointsPerMM = value
        guard isActualSize else { return }
        if value == nil { fit() } else { holdActualSize(); changed(textures: true) }
    }

    /// The zoom that puts the table at its real size in the view as it is now.
    var actualZoom: Double? {
        guard let p = pointsPerMM, viewport.sFit > 0 else { return nil }
        return p / viewport.sFit
    }

    /// The zoom's limits made to hold the real size, which may lie under fit (a small table in a large
    /// window) or past 8x; back to 1-8x once the view is at rest and not at Actual Size.
    func widenLimits(for z: Double) {
        viewport.zoomFloor = min(1, z)
        viewport.zoomCeiling = max(LightTable.zoomMax, z)
    }

    /// 1:1 about the middle of the view, eased as every zoom is; a second call goes back to fit.
    func actualSize() {
        if isActualSize { fit(); return }
        guard let z = actualZoom else { return }
        finishGlide()
        widenLimits(for: z)
        zoom(to: z, around: nil, actual: true)
        say(L("Actual Size"))
    }

    /// At Actual Size, the zoom set again for the view's new fit: the same points a millimetre,
    /// the same table point in the middle.
    func holdActualSize() {
        guard let z = actualZoom else { isActualSize = false; return }
        widenLimits(for: z)
        zoomTween = nil
        zoomCarry = nil
        viewport.zoomAt(z, world: viewport.toWorld(viewport.middle), screen: viewport.middle)
    }

    /// The limits back to 1-8x when nothing needs them wider, and the view brought within them.
    func narrowLimitsAtRest() {
        guard !isActualSize, viewport.zoomFloor != 1 || viewport.zoomCeiling != LightTable.zoomMax,
              zoomTween == nil, glide == nil, viewTween == nil, turnTween == nil, fingers == nil, carrying == nil else { return }
        viewport.zoomFloor = 1
        viewport.zoomCeiling = LightTable.zoomMax
        settleView(about: viewport.middle)
    }

    func fit() { zoom(to: 1) }

    /// The loupe under a view point, following it, the lens clear of the finger above it (the
    /// website's touch loupe); nil puts it away. It magnifies what the view shows, three times.
    /// The point the loupe looks at, on the screen.
    var loupeCentre: CGPoint { loupePoint }
    /// The table's circle the small lens shows at the loupe's own power, view points: what the drawn loupe's foot
    /// rings (the renderer's span, `lensPad · lensRadius / mag`). Its own power, not the live one: after a hold the
    /// live one eases back from 8× and the ring, drawn at that moment, stayed tiny.
    func loupeFootRadius(power: Double) -> CGFloat {
        CGFloat(LightTable.lensPad * viewport.smallLensRadius / max(power, 1))
    }

    // MARK: this app: leaning in, the lamp

    /// The loupe held still leans in (the other project's "凑近": 8×, or 1.6× a power already past it) and
    /// eases back when the finger lifts.
    /// `fromPress`: the long press's own lean (the big lens). The table's gesture, cancelled as that press begins,
    /// ends its lean a beat later — which put the big lens straight back to 3×: while the big lens is up, only the
    /// press itself may end its lean.
    func loupeLean(_ on: Bool, fromPress: Bool = false) {
        if !on, LightTable.bigLens, !fromPress { return }
        if on {
            guard leanBase == nil, loupeOn else { return }
            leanBase = LightTable.mag
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            easeMag(to: LightTable.mag < 8 ? 8 : LightTable.mag * 1.6)
        } else {
            guard let base = leanBase else { return }
            leanBase = nil
            easeMag(to: base)
        }
    }

    func easeMag(to target: Double) {
        leanTask?.cancel()
        let from = LightTable.mag
        leanTask = Task { @MainActor [weak self] in
            let steps = 14
            for i in 1...steps {
                guard !Task.isCancelled else { return }
                let t = Double(i) / Double(steps), e = 1 - pow(1 - t, 3)
                LightTable.mag = from + (target - from) * e
                self?.changed(textures: i == steps)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }


    func immersiveLoupe(at p: CGPoint?, keep: Bool = false) {
        immersiveEnd?.cancel()
        immersive = p != nil
        if p == nil, keep {
            LightTable.bigLens = false
            lensOnPointer = false
            loupe(at: loupePoint)       // the small lens, at the finger's last place
            return
        }
        if let p {
            LightTable.bigLens = true
            // Held clear of the finger as the small lens is (`LightTableLoupePlace`): centred on it, the finger
            // sat in the middle of what it looked at.
            lensOnPointer = false
            loupe(at: p)
        } else {
            loupe(at: nil)
            // Let the fade finish at its size before the lens goes back to the small one.
            immersiveEnd = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                LightTable.bigLens = false
                self?.lensOnPointer = false
                self?.kick()
            }
        }
    }

    /// The lamp switched: off dims the pad (and the films on it) to an unlit diffuser; on comes up past where it
    /// settles, a tube striking, then falls back (the other project's "短暂过曝回落").
    func setLamp(on: Bool, glow target: Double, peak: Double) {
        lampTask?.cancel()
        let from = glow
        lampTask = Task { @MainActor [weak self] in
            @MainActor func ramp(_ a: Double, _ b: Double, ms: Int, steps: Int) async {
                for i in 1...steps {
                    guard !Task.isCancelled else { return }
                    let t = Double(i) / Double(steps)
                    self?.glow = a + (b - a) * (1 - pow(1 - t, 2))
                    try? await Task.sleep(for: .milliseconds(ms / steps))
                }
            }
            if on {
                await ramp(from, peak, ms: 110, steps: 6)
                await ramp(peak, target, ms: 650, steps: 30)
            } else {
                await ramp(from, target, ms: 220, steps: 12)
            }
        }
    }

    func loupe(at p: CGPoint?) {
        if let p { loupePoint = p }
        loupeStand = p
        if p != nil && !loupeOn && loupeA < 0.003 { loupePlace.reset() }
        loupeOn = p != nil
        changed(textures: true)
    }

    /// A finger resting on a film: after 110 ms it rises towards the eye (the press's pop), until
    /// it lifts or the touch becomes a gesture. A look only; nothing opens.
    func press(_ id: UUID?) {
        pressTimer?.cancel()
        for k in shown.keys where shown[k]?.pressed == true { shown[k]?.pressed = false }
        if let id {
            pressTimer = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled, let self else { return }
                self.shown[id]?.pressed = true
                self.changed(textures: false)
            }
        }
        changed(textures: false)
    }
}
