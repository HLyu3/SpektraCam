//  LightTableController+Gestures.swift — the gesture state machine's side of the table: holds, carries, presses,
//  fingers down/up, a pinch resize and the Click tool's free turn. The recognizers live in LightTableGestures.swift.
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
    // MARK: gestures, between their start and end

    /// The film under a view point, top first. A film smaller than a finger on the screen (under
    /// 44 points across) is also hit within a 44-point box about its centre, the pile deciding
    /// where boxes overlap (design/lighttable, "Small films", `lighttable_targets.svg`).
    func film(at p: CGPoint) -> UUID? {
        if let id = model.hit(viewport.toWorld(p), shown: { [shown] id in
            shown[id].map { (CGPoint(x: $0.px, y: $0.py), $0.angle, CGSize(width: $0.sw, height: $0.sh)) }
        }) { return id }
        let s = viewport.s, half = 22.0
        for id in model.order.reversed() {
            guard let v = shown[id], !v.leaving, min(v.sw, v.sh) * s < 2 * half else { continue }
            let c = viewport.toScreen(CGPoint(x: v.px, y: v.py))
            if abs(p.x - c.x) <= half && abs(p.y - c.y) <= half { return id }
        }
        return nil
    }

    /// Fingers came down on the table, or the last one lifted. While they are down the view draws
    /// at the display's rate (`needsFrames`), so a pinch or a carry is drawn on every frame the
    /// screen shows, 120 a second on a ProMotion screen. A finger landing stops whatever the view
    /// was doing on its own (a double tap's zoom, the rubber band's way back) where it is, so the
    /// fingers take it from there; the last one lifting with the view still past its limits (a tap
    /// that stopped the way back) sends it back.
    func fingers(down: Bool) {
        if down {
            finishGlide()
            zoomTween = nil
            zoomCarry = nil
            viewTween = nil
            turnTween = nil         // stopped where it is: the fingers take it from there
        } else if fingers == nil && carrying == nil && zoomTween == nil && turnTween == nil && !viewport.isSettled {
            settleView(about: viewport.middle)
        }
        fingersDown = down
        touched()
        changed(textures: false)
    }

    /// The view taken hold of by fingers at these view points (`LightTableFingers`): one pans it,
    /// two or more pan and zoom it, about their middle.
    func beginHold(_ points: [CGPoint]) {
        finishGlide()
        press(nil)
        zoomTween = nil
        zoomCarry = nil
        viewTween = nil
        turnTween = nil
        fingers = LightTableFingers(points, viewport)
        loupe(at: nil)
        touched()
    }

    /// The fingers holding the view are now at these points: it follows them. A finger more or less
    /// takes the hold again, and nothing moves on that step.
    func hold(_ points: [CGPoint]) {
        guard var f = fingers else { return }
        f.move(points, &viewport)
        fingers = f
        // A pinch leaves Actual Size; a pan keeps it.
        if isActualSize, let z = actualZoom, abs(viewport.zoom / z - 1) > 0.005 { isActualSize = false }
        fingersDown = true
        touched()
        changed(textures: false)
    }

    /// The fingers let go of the view, their middle last at `p`: past a limit, it eases back.
    func endHold(about p: CGPoint) {
        guard fingers != nil else { return }
        fingers = nil
        if !isActualSize { viewport.zoomFloor = 1; viewport.zoomCeiling = LightTable.zoomMax }
        settleView(about: p)
        changed(textures: true)
    }

    /// Back within 1–8× and the table, eased over 300 ms (at once with Reduce Motion).
    func settleView(about p: CGPoint) {
        guard !viewport.isSettled else { return }
        let to = viewport.settled(about: p)
        if reduce || still { viewport = to; changed(textures: true); return }
        viewTween = (viewport.zoom, viewport.cx, viewport.cy, to, CACurrentMediaTime())
        changed(textures: false)
    }

    /// A film taken up by fingers at these view points: it rises, comes to the top and is chosen.
    /// One finger carries it; `turns`, two fingers on the chosen film, also turn it, settling square
    /// within 7°, and it is kept on the light only when they let go (the website's twist).
    func beginCarry(_ id: UUID, _ points: [CGPoint], turns: Bool) {
        finishGlide()
        guard let it = model.item(id), it.on, !points.isEmpty else { return }
        press(nil)
        endCarry()
        zoomTween = nil
        zoomCarry = nil
        carrying = (id, LightTableCarry(points, viewport, centre: it.centre, turn: it.rot), turns)
        model.toFront(id)
        shown[id]?.held = true
        selected = id
        loupe(at: nil)
        touched()
        rebuildDrawn()
        changed(textures: false)
    }

    /// The fingers carrying the film are now at these points: it follows them at once (no easing
    /// under a finger); a finger more or less takes the hold again from where it lies.
    func carry(_ points: [CGPoint]) {
        guard var c = carrying, let it = model.item(c.id) else { return }
        let to = c.carry.move(points, viewport, centre: it.centre)
        carrying = c
        fingersDown = true
        guard let to else { return }
        model.moveTo(c.id, to.centre, keepOn: !c.turns)
        if c.turns { setTurn(c.id, LightTable.settle(to.turn, snap: LightTable.snapTouch)) }
        if let it = model.item(c.id) {
            shown[c.id]?.px = it.x; shown[c.id]?.py = it.y
            if c.turns { shown[c.id]?.angle = it.rot; turningAngle = LightTable.degrees(it.rot) }
        }
        touched()
        changed(textures: false)
    }

    /// The film let go of: on the light, kept; a turn said.
    func endCarry() {
        guard let c = carrying else { return }
        carrying = nil
        turningAngle = nil
        shown[c.id]?.held = false
        model.keepOn(c.id)
        if c.turns, let it = model.item(c.id) { say(L("\(caption(c.id)), at \(LightTable.degrees(it.rot)).")) }
        store.save(model)
        changed(textures: true)
    }

    // MARK: this app: a film resized by a pinch


    func resizeFilm(_ id: UUID, to size: CGSize) {
        model.setSize(id, size)
        changed(textures: true)
    }

    func endResize(_ id: UUID) {
        model.keepOn(id)
        store.save(model)
        if let it = model.item(id) { onResized?(id, it.size) }
        changed(textures: true)
    }

    /// A tap: the film under it chosen, or none (`select(g.under)`).
    func tap(at p: CGPoint) { select(film(at: p)); touched() }

    /// A double tap off a film: zoomed to 2.5× about it, or back to fit (`dblclick`). On a film
    /// (the host's, Photos' double tap to content): zoomed so the film fills the view, or back.
    func doubleTap(at p: CGPoint) {
        if let id = film(at: p) {
            if viewport.isZoomed { fit() } else { zoomToFilm(id) }
        } else {
            zoom(to: viewport.isZoomed ? 1 : 2.5, around: p)
        }
        touched()
    }

    // MARK: the Mac's Click tool and its free turn (2026-10-24, the website's)

    /// The Click tool: a click on a film picks it up (lifted, to the top, chosen) at view point `p`; it follows
    /// the pointer (`follow`) until the next click puts it down (`putDown`).
    func pickUp(_ id: UUID, at p: CGPoint) {
        guard model.item(id)?.on == true else { return }
        if held != nil { putDown() }
        heldFrom = model.item(id)?.centre
        beginCarry(id, [p], turns: false)
        held = id
    }

    /// The pointer moved with a film in hand: the film with it, kept on the light.
    func follow(_ p: CGPoint) {
        guard held != nil else { return }
        carry([p])
    }

    /// The film in hand put down where it is, or (`back`, Escape) where it was picked up. The film put down.
    @discardableResult
    func putDown(back: Bool = false) -> UUID? {
        guard let id = held else { return nil }
        held = nil
        if back, let from = heldFrom { model.moveTo(id, from, keepOn: true) }
        heldFrom = nil
        endCarry()
        fingers(down: false)
        rebuildDrawn()
        changed(textures: true)
        return id
    }

    /// A free turn begins (the Click tool, from just outside a corner, or two fingers on a trackpad): the film
    /// chosen, to the top, a little lifted, its angle said while it turns.
    func beginTurn(_ id: UUID) {
        guard model.item(id)?.on == true else { return }
        finishGlide()
        press(nil)
        model.toFront(id)
        shown[id]?.turning = true
        selected = id
        if let it = model.item(id) { turningAngle = LightTable.degrees(it.rot) }
        rebuildDrawn()
        touched()
        changed(textures: false)
    }

    /// The film at an angle, radians counter-clockwise, as the turn has settled it.
    func turnFreely(_ id: UUID, to rot: Double) {
        guard model.item(id)?.on == true else { return }
        setTurn(id, rot)
        shown[id]?.angle = rot
        turningAngle = LightTable.degrees(rot)
        fingersDown = true
        touched()
        changed(textures: false)
    }

    /// The turn let go of: kept on the light, kept, and said.
    func endTurn(_ id: UUID) {
        shown[id]?.turning = false
        turningAngle = nil
        model.keepOn(id)
        fingersDown = false
        if let it = model.item(id) { say(L("\(caption(id)), at \(LightTable.degrees(it.rot)).")) }
        store.save(model)
        changed(textures: true)
    }
}
