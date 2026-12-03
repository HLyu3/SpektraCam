//  LightTableController+Intents.swift — what a page asks of the table: add, remove, move, turn, select, zoom, fit,
//  tidy, scatter, share, the paper and its turn. Split out of LightTableController.swift (2026-12-03).

import CoreGraphics
import CoreText
import Foundation
import Metal
import Observation
import QuartzCore
import UIKit

@MainActor
extension LightTableController {
    // MARK: intents

    /// Frames onto the table, in order, each at the free spot nearest `at` (the view's middle when
    /// none is given): `place`. A frame already on it comes to the top; one on its way off is put
    /// back where it was. The last one placed is chosen. The count placed: the table holds 99.
    @discardableResult
    func add(_ ids: [UUID], at: CGPoint? = nil) -> Int {
        var placed = 0
        let where_ = at ?? CGPoint(x: viewport.cx, y: viewport.cy)
        for id in ids {
            guard let f = frames[id] else { continue }
            let size = LightTableFrames.size(of: f, bodySeed: bodySeed)
            if var s = shown[id], s.leaving, let it = model.item(id) {
                guard model.place(id, size: size, kept: .init(x: it.x, y: it.y, rot: it.rot, portrait: model.portrait, paper: model.paper))
                else { break }
                s.leaving = false
                s.lift = 0
                shown[id] = s
            } else {
                let was = model.order.contains(id)
                guard model.place(id, size: size, at: where_) else { break }
                if !was, let it = model.item(id) {
                    var s = LightTableShown.placed(it, kept: false)
                    s.ready = textures?.texture(id) != nil
                    shown[id] = s
                }
            }
            read(id, f)
            placed += 1
            selected = id
        }
        // One sentence for a reader, however many were laid down (design/lighttable, VoiceOver).
        if placed == 1, let id = selected, let it = model.item(id) { say(L("\(caption(id)) is on the table, \(sizeText(it)).")) }
        else if placed > 1 { say(L("Laid down \(placed)")) }
        rebuildDrawn()
        store.save(model)
        changed(textures: true)
        return placed
    }

    /// Off the table (`takeOff`): it fades off, lifted, and waits to be put back.
    func remove(_ id: UUID) {
        guard model.item(id)?.on == true else { return }
        model.takeOff(id)
        shown[id]?.leaving = true
        shown[id]?.lift = 0.8
        shown[id]?.held = false
        if selected == id { selected = nil }
        letsGo?([id])
        say(L("\(caption(id)) is off the table."))
        rebuildDrawn()
        store.save(model)
        changed(textures: true)
    }

    /// Moved by so many millimetres, kept on the light, to the top.
    func move(_ id: UUID, by d: CGVector) {
        guard model.item(id)?.on == true else { return }
        model.toFront(id)
        model.move(id, by: d)
        rebuildDrawn()
        store.save(model)
        changed(textures: true)
    }

    /// Turned by so many radians, counter-clockwise on the table. Within a two-finger turn the
    /// turn counts from where it began, and settles square within 7° (`settle`, `SNAP_TOUCH`);
    /// alone, it settles within 4°.
    func turn(_ id: UUID, byRadians r: Double) {
        guard let it = model.item(id), it.on, carrying?.id != id else { return }
        model.toFront(id)
        setTurn(id, LightTable.settle(it.rot + r))
        model.keepOn(id)
        rebuildDrawn()
        store.save(model)
        changed(textures: true)
    }

    /// A quarter turn to the right (`dir` −1), or to the left (1): the website's Rotate 90°.
    func turnQuarter(_ id: UUID, dir: Int = -1) {
        guard model.item(id)?.on == true else { return }
        model.turnQuarter(id, dir: dir)
        if let it = model.item(id) { say(L("\(caption(id)), at \(LightTable.degrees(it.rot)).")) }
        rebuildDrawn()
        store.save(model)
        changed(textures: true)
    }

    /// Turned to an angle, radians counter-clockwise, exactly: the Turn ruler, whose own detent at
    /// square is the only settling (design/lighttable L6). Kept on the light, to the top.
    func setAngle(_ id: UUID, radians r: Double) {
        guard model.item(id)?.on == true else { return }
        model.toFront(id)
        setTurn(id, r)
        model.keepOn(id)
        rebuildDrawn()
        store.save(model)
        changed(textures: true)
    }

    /// Every film off the table at once (`···` › Take All Off): they fade off, and wait.
    func removeAll() {
        guard !model.order.isEmpty else { return }
        let n = model.order.count
        for id in model.order {
            model.takeOff(id)
            shown[id]?.leaving = true
            shown[id]?.lift = 0.8
            shown[id]?.held = false
        }
        selected = nil
        letsGo?(Set(model.items.map(\.id)))
        say(L("Taken all off, \(n)"))
        rebuildDrawn()
        store.save(model)
        changed(textures: true)
    }

    /// Every film square, in rows, in the order given (`···` › Tidy Up, `LightTableModel.tidy`);
    /// fanned over each other, evenly, when they do not all fit.
    func tidyUp(_ ids: [UUID]) {
        guard !model.order.isEmpty else { return }
        model.tidy(ids)
        say(L("Tidied up"))
        rebuildDrawn()
        store.save(model)
        changed(textures: true)
    }

    /// Every film scattered over the light at random, a little turned (`···` › Scatter, 打乱,
    /// `LightTableModel.scatter`), from a new seed each time. The films glide there together on the
    /// table's spring, lifted on the way and set down (`TableGlide`).
    func scatter() {
        guard !model.order.isEmpty else { return }
        model.scatter(seed: UInt64.random(in: .min ... .max))
        say(L("Scattered"))
        rearranged()
    }

    /// Every film laid square at random, as films are first put down (`···` › Random, 随机,
    /// `LightTableModel.random`), from a new seed each time, gliding there as `scatter` does.
    func random() {
        guard !model.order.isEmpty else { return }
        model.random(seed: UInt64.random(in: .min ... .max))
        say(L("Laid at random"))
        rearranged()
    }

    /// The films moved all at once (Scatter, Random): they glide to their places on the table's
    /// spring, the view to fit, the table itself unchanged.
    func rearranged() {
        rebuildDrawn()
        beginGlide(from: drawnHalf ?? model.half)
        store.save(model)
        changed(textures: true)
    }

    /// The table at a size and a way up, the page's Size and Orientation (`LightTableModel.relayout`):
    /// every film carried in proportion and kept on the light, a tidied table tidied again, none
    /// left out. The pad, the films and the view glide there together (`TableGlide`); at once under
    /// Reduce Motion. False when it already was.
    @discardableResult
    func setTable(paper: LightTablePaper, portrait: Bool) -> Bool {
        guard paper != model.paper || portrait != model.portrait else { return false }
        let from = drawnHalf ?? model.half
        model.relayout(paper: paper, portrait: portrait)
        beginGlide(from: from)
        say(paper.name + ", " + (portrait ? L("Portrait") : L("Landscape")))
        store.save(model)
        changed(textures: true)
        return true
    }

    /// The glide from a pad of half size `from` to the table as it now is: each film from where it
    /// is shown this moment, the view from its zoom to fit. A glide already under way is taken up
    /// from where it is, so a second tap in the middle of one does not jump.
    func beginGlide(from: CGSize) {
        isActualSize = false
        zoomTween = nil
        zoomCarry = nil
        viewTween = nil
        if reduce || still || !viewport.measured {
            glide = nil
            drawnHalf = nil
            if viewport.measured { viewport.measure(size: viewport.size, inset: viewport.inset, half: model.half) }
            viewport.zoomAt(1, world: .zero, screen: viewport.middle)
            return
        }
        var films: [UUID: TableGlide.Pose] = [:]
        for (id, s) in shown { films[id] = .init(x: s.px, y: s.py, angle: s.angle) }
        glide = TableGlide(from: from, to: model.half, films: films, zoom: viewport.zoom, centre: viewport.toWorld(viewport.middle),
                           t0: CACurrentMediaTime())
        drawnHalf = from
    }

    /// The glide brought to its end at once: fingers landed on the table in the middle of it.
    func finishGlide() {
        guard glide != nil else { return }
        glide = nil
        drawnHalf = nil
        viewport.measure(size: viewport.size, inset: viewport.inset, half: model.half)
        viewport.zoomAt(1, world: .zero, screen: viewport.middle)
        for id in drawn {
            guard let it = model.item(id), it.on else { continue }
            shown[id]?.px = it.x; shown[id]?.py = it.y; shown[id]?.angle = it.rot; shown[id]?.lift = 0
        }
        texturesStale = true
    }

    /// Before the view changes shape: whatever fingers or a tween were doing is brought to rest.
    func letGoForTurn() {
        if carrying != nil { endCarry() }
        fingers = nil
        fingersDown = false
        press(nil)
        finishGlide()
        // A zoom asked and still on its way (Fit, then the Mac's rail put away at once) lands where it was going,
        // rather than being dropped half way.
        if let z = zoomTween, zoomCarry == nil { viewport.setZoom(z.to, at: z.at) }
        zoomTween = nil
        zoomCarry = nil
        viewTween = nil
        turnTween = nil
    }

    /// The view from the scale and middle it had in its old shape (`before`) to where it settles
    /// in the new one, which `measure` has just laid out.
    func beginTurnGlide(from before: LightTableViewport) {
        let to = viewport
        guard !(reduce || still), before.s > 0, to.sFit > 0 else { return }
        let zoom = before.s / to.sFit
        // nothing to glide: the same scale and the same middle
        if abs(log(zoom / to.zoom)) < 1e-3 && abs(before.cx - to.cx) * to.s < 0.5 && abs(before.cy - to.cy) * to.s < 0.5 { return }
        viewport.put(zoom: zoom, cx: before.cx, cy: before.cy)
        turnTween = (zoom, before.cx, before.cy, to, CACurrentMediaTime())
    }

    /// The table as it is, to be put back by `restore` (the page's Undo).
    func snapshot() -> LightTableModel { model }

    /// The table put back as it was (the page's Undo of a take-off, Tidy Up or Take All Off): the
    /// films on it then come back to their places — easing there from where they are, or fading
    /// in where they had already gone — and the films put down since fade off. A frame the library
    /// has let go of meanwhile stays off.
    func restore(_ kept: LightTableModel) {
        let before = Set(model.order)
        var next = kept
        for it in kept.items where frames[it.id] == nil { next.forget(it.id) }
        // the table's size or its way up coming back too: the pad and the films glide back together
        let from = drawnHalf ?? model.half
        model = next
        for it in model.pile {
            if var s = shown[it.id] {
                s.leaving = false
                s.lift = 0
                shown[it.id] = s
            } else {
                var s = LightTableShown.placed(it, kept: true)
                s.ready = textures?.texture(it.id) != nil
                shown[it.id] = s
            }
            if let f = frames[it.id] { read(it.id, f) }
        }
        for id in before where !model.order.contains(id) {
            shown[id]?.leaving = true
            shown[id]?.lift = 0.8
            shown[id]?.held = false
        }
        if let s = selected, !model.order.contains(s) { selected = nil }
        if from != model.half { beginGlide(from: from) }
        say(L("Put back"))
        rebuildDrawn()
        store.save(model)
        changed(textures: true)
    }

    /// Zoomed so the film fills the room the controls leave, carried to its middle (a double tap
    /// on a film, VoiceOver's *Zoom to Film*); back to fit when it already does.
    func zoomToFilm(_ id: UUID) {
        guard let it = model.item(id), it.on else { return }
        let e = it.extent, vp = viewport
        let room = CGSize(width: vp.size.width - vp.inset.left - vp.inset.right, height: vp.size.height - vp.inset.top - vp.inset.bottom)
        let z = LightTableModel.clamp(0.85 * min(room.width / (e.width * vp.sFit), room.height / (e.height * vp.sFit)), 1, LightTable.zoomMax)
        if vp.isZoomed && abs(vp.zoom - z) < 0.05 { fit(); return }
        isActualSize = false
        let from = vp.toWorld(vp.middle)
        if reduce || still {
            viewport.zoomAt(z, world: it.centre, screen: vp.middle)
            changed(textures: true)
            return
        }
        zoomTween = (viewport.zoom, z, CACurrentMediaTime(), nil)
        zoomCarry = (from, it.centre)
        changed(textures: false)
    }

    func bringToTop(_ id: UUID) {
        model.toFront(id)
        rebuildDrawn()
        store.save(model)
        changed(textures: false)
    }

    /// Chosen, or none. A film off the table cannot be chosen.
    func select(_ id: UUID?) {
        selected = id.flatMap { model.item($0)?.on == true ? $0 : nil }
        changed(textures: false)
    }

    /// Zoomed to `z` (1–8×) about a view point, eased over 260 ms (`zoomTo`); the middle of the room
    /// the controls leave when none is given.
    func zoom(to z: Double, around p: CGPoint? = nil) {
        zoom(to: z, around: p, actual: false)
    }

    func zoom(to z: Double, around p: CGPoint?, actual: Bool) {
        isActualSize = actual
        zoomCarry = nil
        if reduce || still {
            viewport.setZoom(z, at: p)
            changed(textures: true)
            return
        }
        zoomTween = (viewport.zoom, LightTableModel.clamp(z, viewport.zoomFloor, viewport.zoomCeiling), CACurrentMediaTime(), p)
        changed(textures: false)
    }
}
