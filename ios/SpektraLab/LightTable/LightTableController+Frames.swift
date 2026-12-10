//  LightTableController+Frames.swift — each picture: `advance` eases what is shown towards the model, picks the
//  textures, the chosen film's ring and words; plus the harness's settle/texture checks.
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
    // MARK: each picture

    /// Something changed: a picture is due, and — `textures` — the films' sizes may want reading again.
    func changed(textures t: Bool) {
        dirty = true
        if t { texturesStale = true }
        onChange?()
    }

    func kick() { changed(textures: false) }
    func touched() { lastTouch = CACurrentMediaTime() }

    func texturesLanded() {
        for id in shown.keys { shown[id]?.ready = textures?.texture(id) != nil }
        changed(textures: false)
    }


    /// One step of everything towards where it is going (`frame`, `animate`), and the picture to
    /// draw. Nil when nothing has changed since the last one.
    func advance(now: CFTimeInterval = CACurrentMediaTime()) -> (scene: LightTableRenderer.Scene, loupe: LightTableRenderer.Loupe?)? {
        reduce = UIAccessibility.isReduceMotionEnabled
        let dt = min(0.05, max(0, now - last))
        last = now
        var busy = false
        // the films
        for id in drawn {
            guard var s = shown[id] else { continue }
            s.chosen = id == selected && !loupeOn
            let target = model.item(id) ?? LightTableItem(id: id, size: CGSize(width: s.sw, height: s.sh), x: s.px, y: s.py, rot: s.angle)
            if s.step(towards: target, dt: dt, reduce: reduce) { busy = true }
            shown[id] = s
        }
        // the table changing size or turning: the pad, every film and the view on one curve
        if let g = glide {
            let f = TableGlide.share(now - g.t0)
            let half = g.half(at: f)
            drawnHalf = half
            viewport.measure(size: viewport.size, inset: viewport.inset, half: half)
            viewport.zoomAt(exp(log(g.zoom) * (1 - f)), world: CGPoint(x: g.centre.x * (1 - f), y: g.centre.y * (1 - f)),
                            screen: viewport.middle)
            for id in drawn {
                guard let it = model.item(id), it.on, var s = shown[id], let p = g.pose(it, at: f) else { continue }
                s.px = p.pose.x; s.py = p.pose.y; s.angle = f >= 1 ? it.rot : p.pose.angle
                s.lift = max(s.lift, p.lift)
                shown[id] = s
            }
            if f >= 1 { glide = nil; drawnHalf = nil; texturesStale = true } else { busy = true }
        }
        // gone: off the table for good, until it is put back
        let gone = drawn.filter { shown[$0]?.leaving == true && shown[$0]?.presence == 0 }
        if !gone.isEmpty {
            drawn.removeAll { gone.contains($0) }
            for id in gone { shown[id] = nil }
            texturesStale = true
        }
        // the view easing back within its limits
        if let t = viewTween {
            let f = min(1, (now - t.t0) / 0.3), e = 1 - pow(1 - f, 3)
            viewport.put(zoom: exp(log(t.zoom) + (log(t.to.zoom) - log(t.zoom)) * e),
                         cx: t.cx + (t.to.cx - t.cx) * e, cy: t.cy + (t.to.cy - t.cy) * e)
            if f >= 1 { viewport = t.to; viewTween = nil; texturesStale = true } else { busy = true }
        }
        // the view gliding to its fit after the host turned
        if let t = turnTween {
            let f = TableGlide.share(now - t.t0)
            viewport.put(zoom: exp(log(t.zoom) + (log(t.to.zoom) - log(t.zoom)) * f),
                         cx: t.cx + (t.to.cx - t.cx) * f, cy: t.cy + (t.to.cy - t.cy) * f)
            if f >= 1 { viewport = t.to; turnTween = nil; texturesStale = true } else { busy = true }
        }
        // the zoom
        if let z = zoomTween {
            let f = min(1, (now - z.t0) / 0.26), e = 1 - pow(1 - f, 3)
            if let c = zoomCarry {
                let w = CGPoint(x: c.from.x + (c.to.x - c.from.x) * e, y: c.from.y + (c.to.y - c.from.y) * e)
                viewport.zoomAt(z.from + (z.to - z.from) * e, world: w, screen: viewport.middle)
            } else {
                viewport.setZoom(z.from + (z.to - z.from) * e, at: z.at)
            }
            if f >= 1 { zoomTween = nil; zoomCarry = nil; texturesStale = true } else { busy = true }
        }
        // past Actual Size, the zoom's limits back to 1-8x (and the view eased within them)
        narrowLimitsAtRest()
        if viewTween != nil { busy = true }
        // the loupe
        let la = loupeA, on = loupeOn ? 1.0 : 0
        loupeA = reduce ? on : loupeA + (on - loupeA) * (1 - exp(-dt / 0.07))
        if abs(loupeA - on) < 0.004 { loupeA = on }
        if loupeA != la { dirty = true }
        if loupeA != on { busy = true }
        // the lens going round the finger, near an edge
        if loupeA > 0.003, !lensOnPointer, loupePlace.step(finger: loupePoint, view: viewport.size, radius: viewport.lensRadius,
                                            rim: viewport.lensRim, dt: dt, reduce: reduce) {
            busy = true
        }

        // the gloss: a lamp over the top left of the table reflects half way between itself and the
        // eye, which the finger under the loupe stands in for; with no finger the eye drifts, slowly,
        // and then rests, so an idle table draws nothing
        let size = viewport.size, s = viewport.s
        var e = viewport.toWorld(CGPoint(x: size.width / 2, y: size.height / 2))
        var drift = false
        let pointer = loupeOn
        if pointer { e = viewport.toWorld(loupePoint) }
        else if !reduce && !still && now - lastTouch < 20 {
            e.x += sin(now * 0.21) * size.width / s * 0.3
            e.y += cos(now * 0.17) * size.height / s * 0.25
            drift = true
        }
        let l0 = viewport.toWorld(CGPoint(x: size.width * 0.18, y: size.height * 0.1))
        let resting = !pointer && !drift
        let tx = resting ? sheen.x : (l0.x + e.x) / 2, ty = resting ? sheen.y : (l0.y + e.y) / 2
        let gain = pointer ? 0.11 : 0.075
        let k = reduce ? 1 : 1 - exp(-dt / (pointer ? 0.09 : 0.6))
        sheen.x += (tx - sheen.x) * k; sheen.y += (ty - sheen.y) * k; sheen.z += (gain - sheen.z) * k
        let off = abs(tx - sheen.x) + abs(ty - sheen.y) + 100 * abs(gain - sheen.z)
        if off > 0.02 || drift { dirty = true }
        if off > 0.02 && !drift { busy = true }

        if busy { dirty = true }
        if texturesStale && !busy { refreshTextures() }
        // Fingers down keep the display link running; one that has not moved for 3 s no longer
        // does (a lift the recognisers never told would otherwise keep it ticking for nothing).
        if fingersDown && now - lastTouch > 3 { fingersDown = false }
        needsFrames = busy || drift || fingersDown
        guard dirty else { return nil }
        dirty = false
        return (scene(), loupeDraw())
    }

    /// The whole light box as a picture, `longEdge` pixels on its long side (the 导出 item): the films as they lie, the
    /// pad lit at plain white (no EDR boost), a little desk round it. Nil without the GPU.
    func exportPicture(longEdge: Double, sharp: Bool = false) -> CGImage? {
        guard let renderer else { return nil }
        var s = scene()
        s.glow = 1
        let half = model.half, m = 0.04 * max(half.width, half.height)
        let (x0, x1, y0, y1) = (-half.width - m, half.width + m, -half.height - m, half.height + m)
        let px = (x1 - x0) >= (y1 - y0) ? longEdge : longEdge * (x1 - x0) / (y1 - y0)
        if sharp {
            // Each film read again at the size this file shows it (its large develop where there is one), not at the
            // size the screen happened to need: the screen's textures are a few hundred pixels when the table fits it.
            let pxPerMM = px / (x1 - x0)
            var films: [LightTableRenderer.Film] = []
            for (id, film) in zip(drawn.filter { shown[$0] != nil }, s.films) {
                var f = film
                if let frame = frames[id] {
                    let need = min(Int((max(film.size.width, film.size.height) * pxPerMM).rounded(.up)), LightTableSizing.sourceCeiling)
                    if let image = filmImage(frame, edge: need, sharp: true),
                       let t = LightTableTextures.upload(image, edge: need, renderer: renderer)?.0 { f.texture = t }
                }
                films.append(f)
            }
            s.films = films
        }
        return renderer.picture(s, x0: x0, y0: y0, x1: x1, y1: y1, px: px)
    }

    /// A film's picture `edge` pixels long: its large develop when `sharp` and there is one, else its thumbnail.
    func filmImage(_ frame: LibraryFrame, edge: Int, sharp: Bool) -> CGImage? {
        (sharp ? LightTableFullRead.ref(frame).flatMap { LightTableFullRead.image($0, edge: edge) } : nil)
            ?? CGImageSourceCreateWithURL(frame.thumbnail as CFURL, nil).flatMap {
                CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                                            kCGImageSourceThumbnailMaxPixelSize: edge] as CFDictionary)
            }
    }

    /// 只要照片: the films as they lie on white paper — no light box, no desk —, cropped to them with a margin,
    /// `longEdge` pixels on its long side. Drawn with Core Graphics (the table's world is y up, turns counter-clockwise,
    /// as a CGContext's). Nil with no film on the table.
    /// `sheet` (版面): the whole sheet of paper instead, edge to edge, with a printed millimetre scale along its foot —
    /// upstream's Layout Only.
    func exportLayout(longEdge: Double, sharp: Bool, sheet: Bool = false) -> CGImage? {
        let pairs = zip(drawn.filter { shown[$0] != nil }, scene().films).filter { $0.1.presence > 0.5 }
        guard sheet || !pairs.isEmpty else { return nil }
        var box = CGRect.null
        if sheet {
            let half = model.half
            box = CGRect(x: -half.width, y: -half.height, width: 2 * half.width, height: 2 * half.height)
        } else {
            for (_, f) in pairs {
                let c = cos(f.angle), s = sin(f.angle), hw = f.size.width / 2, hh = f.size.height / 2
                let ex = abs(hw * c) + abs(hh * s), ey = abs(hw * s) + abs(hh * c)
                box = box.union(CGRect(x: f.centre.x - ex, y: f.centre.y - ey, width: 2 * ex, height: 2 * ey))
            }
            box = box.insetBy(dx: -0.06 * max(box.width, box.height), dy: -0.06 * max(box.width, box.height))
        }
        let k = min(longEdge, 12000) / max(box.width, box.height)          // px per mm
        let w = Int((box.width * k).rounded()), h = Int((box.height * k).rounded())
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.displayP3),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 0.97, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        for (id, f) in pairs {
            let need = Int((max(f.size.width, f.size.height) * k).rounded(.up))
            guard let frame = frames[id], let image = filmImage(frame, edge: need, sharp: sharp) else { continue }
            let rw = f.size.width * k, rh = f.size.height * k
            ctx.saveGState()
            ctx.translateBy(x: (f.centre.x - box.minX) * k, y: (f.centre.y - box.minY) * k)
            ctx.rotate(by: f.angle)
            ctx.setShadow(offset: CGSize(width: 0, height: -0.004 * rh - 1), blur: 0.02 * max(rw, rh),
                          color: CGColor(gray: 0, alpha: 0.28))
            ctx.draw(image, in: CGRect(x: -rw / 2, y: -rh / 2, width: rw, height: rh))
            ctx.restoreGState()
        }
        if sheet { drawScale(ctx, k: k, width: box.width) }
        return ctx.makeImage()
    }

    /// A printed ruler along the sheet's foot: a tick each 10 mm, longer and numbered each 50.
    func drawScale(_ ctx: CGContext, k: Double, width mm: Double) {
        let ink = CGColor(gray: 0.35, alpha: 1)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(max(1, 0.25 * k))
        let foot = 4 * k
        var x = 10.0
        while x < mm {
            let long = Int(x) % 50 == 0
            ctx.move(to: CGPoint(x: x * k, y: foot))
            ctx.addLine(to: CGPoint(x: x * k, y: foot + (long ? 3 : 1.5) * k))
            if long {
                let label = NSAttributedString(string: "\(Int(x))", attributes: [
                    .font: CTFontCreateWithName("Menlo" as CFString, 2.2 * k, nil),
                    .foregroundColor: ink])
                let line = CTLineCreateWithAttributedString(label)
                let w = CTLineGetTypographicBounds(line, nil, nil, nil)
                ctx.textPosition = CGPoint(x: x * k - w / 2, y: foot + 3.8 * k)
                CTLineDraw(line, ctx)
            }
            x += 10
        }
        ctx.strokePath()
    }

    /// 海报: the lit table on white paper with a line under it — the app's name, the day and the films on it.
    func exportPoster(longEdge: Double, sharp: Bool) -> CGImage? {
        guard let table = exportPicture(longEdge: longEdge * 0.86, sharp: sharp) else { return nil }
        let tw = Double(table.width), th = Double(table.height)
        let margin = 0.07 * max(tw, th), foot = 0.09 * max(tw, th)
        let w = Int((tw + 2 * margin).rounded()), h = Int((th + 2 * margin + foot).rounded())
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 0.985, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setShadow(offset: CGSize(width: 0, height: -0.006 * th), blur: 0.025 * max(tw, th), color: CGColor(gray: 0, alpha: 0.22))
        ctx.draw(table, in: CGRect(x: margin, y: margin + foot, width: tw, height: th))
        ctx.setShadow(offset: .zero, blur: 0)
        // The line: name left, the day and the films right.
        let size = foot * 0.26
        let films = Array(NSOrderedSet(array: drawn.compactMap { frames[$0]?.caption }.filter { !$0.isEmpty })) as? [String] ?? []
        let right = ([Date().formatted(date: .long, time: .omitted)] + films.prefix(4)).joined(separator: "  ·  ")
        func draw(_ text: String, _ font: CTFont, _ grey: CGFloat, leftAt x: Double?, rightAt r: Double?) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: CGColor(gray: grey, alpha: 1)]))
            let lw = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.textPosition = CGPoint(x: x ?? ((r ?? 0) - lw), y: margin + foot * 0.38)
            CTLineDraw(line, ctx)
        }
        draw("Spektra Cam", CTFontCreateWithName("Georgia-Bold" as CFString, size * 1.25, nil), 0.12, leftAt: margin, rightAt: nil)
        draw(right, CTFontCreateWithName("Menlo" as CFString, size * 0.62, nil), 0.4, leftAt: nil, rightAt: Double(w) - margin)
        return ctx.makeImage()
    }

    /// The films lying on the table (for the export's 清晰版 step).
    var filmsOnTable: [UUID] { drawn }

    func scene() -> LightTableRenderer.Scene {
        var films: [LightTableRenderer.Film] = []
        films.reserveCapacity(drawn.count)
        for id in drawn {
            guard let s = shown[id] else { continue }
            films.append(LightTableRenderer.Film(centre: CGPoint(x: s.px, y: s.py), angle: s.angle, size: s.drawnSize,
                                                 presence: s.presence, shadow: s.shadow, texture: textures?.texture(id)))
        }
        var scene = LightTableRenderer.Scene(half: drawnHalf ?? model.half, films: films, sheen: SIMD3(Float(sheen.x), Float(sheen.y), Float(sheen.z)),
                                             darkDesk: darkDesk, glow: Float(glow))
        scene.prints = prints
        return scene
    }

    /// The lens: grown with its fade, round the finger and clear of it, inside the view
    /// (`LightTableLoupePlace`: above where it can be, beside or below near the top, eased round).
    func loupeDraw() -> LightTableRenderer.Loupe? {
        guard loupeA > 0.003 else { return nil }
        let R = viewport.lensRadius, rim = viewport.lensRim
        let grow = reduce ? 1 : 0.86 + 0.14 * loupeA
        let out = R + rim + 2
        let at = lensOnPointer
            ? CGPoint(x: LightTableModel.clamp(loupePoint.x, out, max(out, viewport.size.width - out)),
                      y: LightTableModel.clamp(loupePoint.y, out, max(out, viewport.size.height - out)))
            : loupePlace.centre(finger: loupePoint, view: viewport.size, radius: R, rim: rim)
        return LightTableRenderer.Loupe(at: at, looks: viewport.toWorld(loupePoint), radius: R * grow,
                                        rim: rim * grow, targetRadius: R, alpha: loupeA)
    }

    /// Which film needs which size now: its long edge on the screen, three times that under the
    /// loupe; a film out of the view at the size it has in the fitted view.
    func refreshTextures() {
        texturesStale = false
        textures?.update(wants())
    }

    func wants() -> [LightTableTextures.Want] {
        let size = viewport.size, s = viewport.s
        let a = viewport.toWorld(.zero), b = viewport.toWorld(CGPoint(x: size.width, y: size.height))
        let view = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        var lens: CGRect?
        if loupeOn {
            let c = viewport.toWorld(loupePoint), r = LightTable.lensPad * viewport.lensRadius / (s * LightTable.mag)
            lens = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        }
        var wants: [LightTableTextures.Want] = []
        wants.reserveCapacity(drawn.count)
        for id in drawn {
            guard let it = model.item(id), it.on || shown[id]?.leaving == true else { continue }
            let e = it.extent
            let box = CGRect(x: it.x - e.width / 2, y: it.y - e.height / 2, width: e.width, height: e.height)
            let long = max(it.w, it.h)
            var px = long * viewport.sFit * scale
            let inView = box.intersects(view)
            if inView { px = long * s * scale }
            if let lens, box.intersects(lens) { px = long * s * LightTable.mag * scale }
            let f = frames[id]
            wants.append(.init(id: id, source: sources[id] ?? .none, pixels: px, visible: inView, aspect: it.w / max(it.h, 1e-6),
                               full: fulls[id], keptEdge: f.flatMap(LightTableFrames.keptEdge(of:)),
                               hasMore: f.map { canMakeFull?($0) ?? false } ?? false))
        }
        return wants
    }

    // MARK: the chosen film's ring, words

    /// The chosen film's outline on the screen (the website's keyboard ring, `placeRing`): its
    /// centre, its size with 4 points round it, and its angle on the screen (clockwise).
    var ring: (centre: CGPoint, size: CGSize, angle: Double)? {
        guard let id = selected, let s = shown[id], model.item(id)?.on == true else { return nil }
        let c = viewport.toScreen(CGPoint(x: s.px, y: s.py))
        return (c, CGSize(width: s.sw * viewport.s + 8, height: s.sh * viewport.s + 8), -s.angle)
    }

    /// The develop rings of the films whose picture is being made: each at its film's middle on the
    /// screen this moment, with how far it is (below 0: waiting its turn). Not under the loupe.
    var makingRings: [(id: UUID, centre: CGPoint, progress: Double)] {
        guard !loupeOn else { return [] }
        return making.compactMap { id, p in
            guard let s = shown[id], model.item(id)?.on == true else { return nil }
            return (id, viewport.toScreen(CGPoint(x: s.px, y: s.py)), p)
        }
    }

    /// A film's box on the screen, points: the bounds of its turned outline as drawn now
    /// (VoiceOver's frame for it).
    func screenBox(_ id: UUID) -> CGRect? {
        guard let s = shown[id], model.item(id)?.on == true else { return nil }
        let c = abs(cos(s.angle)), n = abs(sin(s.angle))
        let w = (c * s.sw + n * s.sh) * viewport.s, h = (n * s.sw + c * s.sh) * viewport.s
        let p = viewport.toScreen(CGPoint(x: s.px, y: s.py))
        return CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
    }

    func caption(_ id: UUID) -> String {
        frames[id].map(LightTableFrames.caption(of:)) ?? ""
    }

    func sizeText(_ it: LightTableItem) -> String {
        let l = it.lying
        return "\(LightTable.mm(l.width)) × \(LightTable.mm(l.height)) mm"
    }

    func say(_ text: String) {
        announcement = text
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    func setTurn(_ id: UUID, _ rot: Double) { model.setRotation(id, rot) }

    /// The draw order: the pile, each film on its way off kept at its place in the order before.
    func rebuildDrawn() {
        let leaving = drawn.enumerated().filter { shown[$0.element]?.leaving == true && !model.order.contains($0.element) }
        var next = model.order
        for (i, id) in leaving { next.insert(id, at: min(i, next.count)) }
        drawn = next
    }

    // MARK: for the harness and the checks

    /// Everything at rest at once: the films where they are going, the zoom where it is going.
    func settleNow() {
        for id in drawn {
            guard var s = shown[id], let it = model.item(id) else { continue }
            s.held = false; s.pressed = false; s.turning = false
            s.px = it.x; s.py = it.y; s.angle = it.rot; s.sw = it.w; s.sh = it.h; s.lift = 0; s.pop = 0
            s.presence = s.ready ? 1 : 0
            shown[id] = s
        }
        drawn.removeAll { shown[$0]?.leaving == true }
        if let z = zoomTween { viewport.setZoom(z.to, at: z.at); zoomTween = nil }
        if let t = viewTween { viewport = t.to; viewTween = nil }
        if let t = turnTween { viewport = t.to; turnTween = nil }
        finishGlide()
        loupeA = loupeOn ? 1 : 0
        dirty = true
        texturesStale = true
    }

    /// The table's textures now, bytes, and the most they have held.
    var textureBytes: (now: Int, peak: Int, budget: Int) {
        (textures?.bytes ?? 0, textures?.peakBytes ?? 0, textures?.budget ?? 0)
    }

    /// Asks for the films' pictures at the sizes the view needs now (the harness, before it waits).
    func requestTextures() { refreshTextures() }

    /// The same, read at once on this thread: a check's still picture, never a page's.
    func requestTexturesNow() {
        texturesStale = false
        textures?.updateNow(wants())
        for id in shown.keys { shown[id]?.ready = textures?.texture(id) != nil }
    }

    /// Every film's picture has landed at the size asked.
    var texturesSettled: Bool {
        guard let textures else { return true }
        return model.pile.allSatisfy { sources[$0.id] == LightTableSource.none || textures.entries[$0.id] != nil } && textures.isIdle
    }
}
