//  LightTableViewport.swift — the view onto the table (zoom, pan, the rubber band under the fingers), what is shown
//  of each film between where it was and where it goes (`LightTableShown`), the table's glide when it turns or changes
//  size, and the pictures' size steps. Split out of LightTableModel.swift (2026-12-03).

import CoreGraphics
import Foundation

// MARK: - the view onto it

/// The orthographic view: the table's point `(cx, cy)` in the middle of the view, `s` points a
/// millimetre (`sFit × zoom`), and the room the page's own controls leave round it (`inset`). The
/// website's `measureStage`, `clampView`, `zoomAt`, `setZoom`, `toWorld` and `toScreen`.
struct LightTableViewport: Equatable, Sendable {
    struct Insets: Equatable, Sendable {
        var top = 48.0, left = 16.0, bottom = 16.0, right = 16.0
    }

    /// The view, points.
    private(set) var size = CGSize(width: 1, height: 1)
    private(set) var inset = Insets()
    private(set) var sFit = 1.0
    private(set) var zoom = 1.0
    var cx = 0.0
    var cy = 0.0
    /// The lit area's half size, mm (`LightTableModel.half`).
    var half = LightTable.half(portrait: false)
    private(set) var measured = false
    /// The zoom's limits: 1–8× (fit to eight times), widened only while the window's Actual Size
    /// (1:1) needs a zoom outside them — a small table fitted larger than life in a large window,
    /// or a large one in a small window (`LightTableController.actualSize`). The host never
    /// changes them.
    var zoomFloor = 1.0
    var zoomCeiling = LightTable.zoomMax

    var s: Double { sFit * zoom }
    var isZoomed: Bool { zoom > 1.01 }

    func toWorld(_ p: CGPoint) -> CGPoint { CGPoint(x: cx + (p.x - size.width / 2) / s, y: cy - (p.y - size.height / 2) / s) }
    func toScreen(_ w: CGPoint) -> CGPoint { CGPoint(x: size.width / 2 + (w.x - cx) * s, y: size.height / 2 - (w.y - cy) * s) }

    /// The table with its frame and the desk round it, mm (`box`).
    var box: CGSize {
        CGSize(width: 2 * (half.width + LightTable.rim + LightTable.desk), height: 2 * (half.height + LightTable.rim + LightTable.desk))
    }

    /// Keep the table in the view: centred while it is smaller than the space the controls leave,
    /// and never pulled clear of that space once it is bigger (`clampAxis`).
    func clampAxis(_ c: Double, _ h: Double, _ view: Double, _ lo: Double, _ hi: Double) -> Double {
        let r = axisRange(h, view, lo, hi)
        return LightTableModel.clamp(c, r.lo, r.hi)
    }

    /// Where the view's centre may lie on one axis at this zoom: one place while the table is smaller
    /// than the room, a range once it is bigger.
    func axisRange(_ h: Double, _ view: Double, _ lo: Double, _ hi: Double) -> (lo: Double, hi: Double) {
        let mn = -h + (view / 2 - lo) / s, mx = h - (view / 2 - hi) / s
        return mn > mx ? ((hi - lo) / (2 * s), (hi - lo) / (2 * s)) : (mn, mx)
    }

    var ranges: (x: (lo: Double, hi: Double), y: (lo: Double, hi: Double)) {
        let b = box
        return (axisRange(b.width / 2, size.width, inset.left, inset.right), axisRange(b.height / 2, size.height, inset.bottom, inset.top))
    }

    mutating func clampView() {
        let b = box
        cx = clampAxis(cx, b.width / 2, size.width, inset.left, inset.right)
        cy = clampAxis(cy, b.height / 2, size.height, inset.bottom, inset.top)
    }

    // MARK: under the fingers: the rubber band

    /// The most the zoom gives past 1× and 8× under the fingers, in its logarithm: e^0.35, about 1.4×.
    static let zoomGive = 0.35

    /// The give past a limit (UIScrollView's rubber band): `o` asked past it, `d` the most it ever
    /// gives; continuous, and the same way back.
    static func band(_ o: Double, _ d: Double) -> Double { (1 - 1 / (o * 0.55 / d + 1)) * d }
    static func unband(_ b: Double, _ d: Double) -> Double { let b = min(b, 0.999 * d); return b * d / ((d - b) * 0.55) }
    static func rubber(_ x: Double, _ lo: Double, _ hi: Double, _ d: Double) -> Double {
        x < lo ? lo - band(lo - x, d) : x > hi ? hi + band(x - hi, d) : x
    }
    static func unrubber(_ x: Double, _ lo: Double, _ hi: Double, _ d: Double) -> Double {
        x < lo ? lo - unband(lo - x, d) : x > hi ? hi + unband(x - hi, d) : x
    }

    /// The view as fingers hold it (`LightTableFingers`): the zoom they ask for, unclamped, with the
    /// table point `w` under the view point `p`. Past 1× and 8×, and past the table's edges, it gives
    /// less and less rather than stopping, so the fingers are never fought and never ignored; a
    /// pure function of what is asked, so the way back retraces the way out. `settled` brings it back.
    mutating func hold(zoom z: Double, world w: CGPoint, screen p: CGPoint) {
        zoom = exp(Self.rubber(log(max(z, 1e-6)), log(zoomFloor), log(zoomCeiling), Self.zoomGive))
        let r = ranges
        cx = Self.rubber(w.x - (p.x - size.width / 2) / s, r.x.lo, r.x.hi, size.width / s)
        cy = Self.rubber(w.y + (p.y - size.height / 2) / s, r.y.lo, r.y.hi, size.height / s)
    }

    /// What `hold` would be given, with the fingers' middle at `p`, to show the view as it is now:
    /// `hold`'s inverse, so fingers can take hold of the view wherever it is, given or not.
    func held(at p: CGPoint) -> (zoom: Double, world: CGPoint) {
        let z = exp(Self.unrubber(log(zoom), log(zoomFloor), log(zoomCeiling), Self.zoomGive))
        let r = ranges
        let x = Self.unrubber(cx, r.x.lo, r.x.hi, size.width / s), y = Self.unrubber(cy, r.y.lo, r.y.hi, size.height / s)
        return (z, CGPoint(x: x + (p.x - size.width / 2) / s, y: y - (p.y - size.height / 2) / s))
    }

    /// Within the table's limits: 1–8×, the table in the view.
    var isSettled: Bool {
        var v = self
        v.zoomAt(zoom, world: CGPoint(x: cx, y: cy), screen: CGPoint(x: size.width / 2, y: size.height / 2))
        return abs(v.zoom - zoom) < 1e-6 && abs(v.cx - cx) * s < 0.01 && abs(v.cy - cy) * s < 0.01
    }

    /// Where the view comes back to when the fingers let go of it past a limit: the zoom brought
    /// within 1–8× about the fingers' last middle `p`, and the table into the view.
    func settled(about p: CGPoint) -> LightTableViewport {
        var v = self
        v.zoomAt(LightTableModel.clamp(zoom, zoomFloor, zoomCeiling), world: toWorld(p), screen: p)
        return v
    }

    /// The zoom and the centre as given, unclamped: a step of the way back (`settled`).
    mutating func put(zoom z: Double, cx x: Double, cy y: Double) { zoom = z; cx = x; cy = y }

    /// Zoom so that the table point `w` sits under the view point `p` (`zoomAt`).
    mutating func zoomAt(_ z: Double, world w: CGPoint, screen p: CGPoint) {
        zoom = LightTableModel.clamp(z, zoomFloor, zoomCeiling)
        cx = w.x - (p.x - size.width / 2) / s
        cy = w.y + (p.y - size.height / 2) / s
        clampView()
    }

    /// The middle of the room the controls leave (`middle`).
    var middle: CGPoint {
        CGPoint(x: size.width / 2 + (inset.left - inset.right) / 2, y: size.height / 2 + (inset.top - inset.bottom) / 2)
    }

    /// Zoom about a view point, the middle when none is given (`setZoom`).
    mutating func setZoom(_ z: Double, at p: CGPoint? = nil) {
        let p = p ?? middle
        zoomAt(z, world: toWorld(p), screen: p)
    }

    /// Pan by a finger's travel in points (`cx = cx0 − dx / s`, `cy = cy0 + dy / s`), clamped.
    mutating func pan(from c0: CGPoint, by d: CGVector) {
        cx = c0.x - d.dx / s
        cy = c0.y + d.dy / s
        clampView()
    }

    /// The view laid out (`measureStage`, its arithmetic): the table fitted in the room the
    /// controls leave, the table point in the middle kept where it was. True when anything moved.
    @discardableResult
    mutating func measure(size new: CGSize, inset newInset: Insets, half newHalf: CGSize) -> Bool {
        guard new.width >= 1, new.height >= 1 else { return false }
        let sameHalf = newHalf == half
        half = newHalf
        inset = newInset
        let b = box
        let fit = max(0.2, min((new.width - inset.left - inset.right) / b.width, (new.height - inset.top - inset.bottom) / b.height))
        let sized = new != size
        // Nothing changed: the view stays as it is. The website clamps here too, but on the host a
        // layout pass comes in the middle of a pinch or a pan, and a clamp then snapped a view the
        // fingers held past the table's edge (the rubber band) back inside for one frame: a 195 pt
        // jump in the simulator's log, 2026-10-17. A view at rest is already within its limits.
        if !sized && fit == sFit && measured && sameHalf { return false }
        let keep = measured ? toWorld(CGPoint(x: size.width / 2, y: size.height / 2)) : nil
        size = new
        sFit = fit
        if let keep { cx = keep.x; cy = keep.y }
        clampView()
        measured = true
        return true
    }

    /// The loupe's lens radius and glass rim, points: the website's for a narrow window.
    var lensRadius: Double {
        LightTable.bigLens ? max(72, min(size.width, size.height) * 0.40) : smallLensRadius
    }
    /// The small lens's radius, whatever the big lens is doing.
    var smallLensRadius: Double { size.width < 600 ? 72 : 102 }
    var lensRim: Double { size.width < 600 ? 5 : 7 }
}

// MARK: - what is shown

/// A film as it is drawn this moment, easing towards where it is to be (`animate`): the website's
/// `px, py, angle, sw, sh, presence, lift, pop`, and what it is doing — held by a finger, pressed,
/// turned, on its way off.
struct LightTableShown: Equatable, Sendable {
    var px = 0.0, py = 0.0, angle = 0.0, sw = 1.0, sh = 1.0
    var presence = 0.0, lift = 0.0, pop = 0.0
    /// Moved, or turned with two fingers: held high.
    var held = false
    /// A finger resting on it: risen towards the eye.
    var pressed = false
    /// Being turned.
    var turning = false
    /// The film chosen on the page: it lies lifted, at the held shadow (design/lighttable, L4).
    var chosen = false
    /// Taken off: fading, until it is gone.
    var leaving = false
    /// Its picture is on the GPU: it fades onto the light.
    var ready = false

    /// The film at rest where it is to be (the share picture's pile, `picture`).
    static func atRest(_ it: LightTableItem, ready: Bool) -> LightTableShown {
        LightTableShown(px: it.x, py: it.y, angle: it.rot, sw: it.w, sh: it.h, presence: ready ? 1 : 0, lift: 0, pop: 0, ready: ready)
    }

    /// A film just put down: not yet on the light, a little lifted, so it falls onto the table; one
    /// put back where it lay is not lifted (`place`).
    static func placed(_ it: LightTableItem, kept: Bool) -> LightTableShown {
        LightTableShown(px: it.x, py: it.y, angle: it.rot, sw: it.w, sh: it.h, presence: 0, lift: kept ? 0 : 0.6, pop: 0)
    }

    /// The website's `ease`: the share of the way to go in `dt` seconds for a time constant `tau`;
    /// all of it with Reduce Motion on.
    static func ease(_ dt: Double, _ tau: Double, reduce: Bool) -> Double { reduce ? 1 : 1 - exp(-dt / tau) }

    /// One step towards `it` (`animate`, one film). True while it is still on its way.
    mutating func step(towards it: LightTableItem, dt: Double, reduce: Bool) -> Bool {
        let tAngle = it.rot
        // the shortest way round to the new angle
        var da = tAngle - angle
        da -= LightTable.jsRound(da / (2 * .pi)) * 2 * .pi
        let want = leaving ? 0.0 : ready ? 1.0 : 0.0
        // held (moved, or turned with two fingers) high, turned a little, pressed by a finger in between
        let lift = held || chosen ? 1.0 : pressed ? 0.6 : turning ? 0.4 : 0
        let pop = pressed ? 1.0 : 0
        let k1 = Self.ease(dt, 0.07, reduce: reduce), k2 = Self.ease(dt, 0.1, reduce: reduce), k3 = Self.ease(dt, 0.13, reduce: reduce)
        px += (it.x - px) * k1; py += (it.y - py) * k1
        angle += da * k2
        sw += (it.w - sw) * k2; sh += (it.h - sh) * k2
        presence += (want - presence) * k3
        self.lift += (lift - self.lift) * k2
        // slow to rise, quick to settle
        self.pop += (pop - self.pop) * Self.ease(dt, pressed ? 0.16 : 0.09, reduce: reduce)
        let off = abs(it.x - px) + abs(it.y - py) + 40 * abs(da) + abs(it.w - sw) + abs(it.h - sh)
            + abs(want - presence) + abs(lift - self.lift) + abs(pop - self.pop)
        if off < 0.004 {
            px = it.x; py = it.y; angle = tAngle; sw = it.w; sh = it.h; presence = want; self.lift = lift; self.pop = pop
            return false
        }
        return true
    }

    /// Its size as drawn: a finger pressing on it lifts it towards the eye (`g = 1 + 0.045 pop`).
    var drawnSize: CGSize { let g = 1 + 0.045 * pop; return CGSize(width: sw * g, height: sh * g) }

    /// Its shadow, between lying and held by how far it is lifted (`sync`'s `lerp`).
    var shadow: LightTable.Shadow {
        let r = LightTable.rest, l = LightTable.lift, k = lift
        return LightTable.Shadow(x: r.x + (l.x - r.x) * k, y: r.y + (l.y - r.y) * k,
                                 blur: r.blur + (l.blur - r.blur) * k, alpha: r.alpha + (l.alpha - r.alpha) * k)
    }
}

// MARK: - the table changing size or turning

/// The table at another size or turned the other way, as it is shown on its way there
/// (`LightTableController.setTable`, and an Undo of it): the pad's half size and every film go from
/// where they were shown to where they now lie **together, on one curve**, and the view eases to fit
/// with them — so a film never lies off a pad that has not yet grown under it, and nothing jumps.
/// Each film goes the straight way to its place and the short way round to its angle, lifted a
/// little on the way as a hand would lift it (its shadow with it), and set down as it arrives.
///
/// The curve is a critically damped spring — quick away, slow into place, no overshoot (a light box
/// does not bounce) — over half a second, drawn at the display's rate, 120 Hz on a ProMotion screen.
/// Reduce Motion: no glide, the table is at once as it is to be. Pure arithmetic: the self-test holds it.
struct TableGlide: Sendable {
    struct Pose: Equatable, Sendable {
        var x: Double
        var y: Double
        var angle: Double
    }

    static let duration = 0.5
    /// The spring's rate, 1/s: e^(−ωt) is 0.06 % at the end, which `share` scales away.
    static let omega = 15.0
    /// How high a film is lifted half way (`LightTableShown.lift`: 1 is held by a finger).
    static let lift = 0.55

    /// The share of the way gone `t` seconds in: `1 − (1 + ωt) e^(−ωt)`, scaled to be exactly 1 at
    /// `duration`, so the last of it is not a step.
    static func share(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        guard t < duration else { return 1 }
        func x(_ t: Double) -> Double { 1 - (1 + omega * t) * exp(-omega * t) }
        return min(1, x(t) / x(duration))
    }

    /// The pad's half size it began from and goes to, mm.
    var from: CGSize
    var to: CGSize
    /// Each film as it was shown when the table changed.
    var films: [UUID: Pose]
    /// The view's zoom then, and the table point in the middle of its room: it eases to fit.
    var zoom: Double
    var centre: CGPoint
    var t0: Double

    func half(at f: Double) -> CGSize {
        CGSize(width: from.width + (to.width - from.width) * f, height: from.height + (to.height - from.height) * f)
    }

    /// A film `f` of the way from where it was shown to where it lies (`it`), and how high it is
    /// lifted: a film that does not move is not lifted. Nil for a film the table did not show then.
    func pose(_ it: LightTableItem, at f: Double) -> (pose: Pose, lift: Double)? {
        guard let p = films[it.id] else { return nil }
        let da = LightTable.unwind(it.rot - p.angle)
        let travel = hypot(it.x - p.x, it.y - p.y) + 20 * abs(da)
        return (Pose(x: p.x + (it.x - p.x) * f, y: p.y + (it.y - p.y) * f, angle: p.angle + da * f),
                Self.lift * min(1, travel / 8) * sin(.pi * f))
    }
}

// MARK: - the pictures' sizes

/// The steps a film's picture is read at, and how they are fitted under one budget
/// (`LightTableTextures`): pure arithmetic, so the self-test holds it.
enum LightTableSteps {
    /// Long edges, pixels: the website's own steps (to 2,048, its `maxEdge` on a host), then 4,096, then
    /// the table's ceiling (`LightTableSizing.sourceCeiling`, 8,224 since 2026-10-24: the largest film any
    /// format makes, a 6 × 17 strip, on A6 pixel for pixel in the largest export). A step above 2,048 is
    /// read only where the view or the loupe shows a film that large — a film on a fitted table is a few
    /// hundred pixels — and the budget still halves the largest first.
    static let steps = [256, 512, 1024, 2048, 4096].filter { $0 < ceiling } + [ceiling]
    static let ceiling = LightTableSizing.sourceCeiling

    /// The step for a long edge of `px` pixels: the first that covers it, never past the ceiling.
    static func step(for px: Double) -> Int { steps.first { Double($0) >= px } ?? ceiling }

    /// Where a film's picture is read from at a step (2026-10-24, the owner: a render "only … where we have
    /// the cache nowhere"), in this order:
    ///
    /// 1. **its kept develop**, where it is as large as the step, or there is no more to the picture than it
    ///    (`hasMore` false: a pair, a picture no larger than its preview): no job;
    /// 2. **its full-size render kept on disk** (`fullKept`): read at the step, no job;
    /// 3. **otherwise one job is asked for** (`asks`) — the full-size render, or for a frame with no more to
    ///    it than its preview and nothing kept, its develop — and meanwhile what there is is shown: the
    ///    kept develop, or for a frame with none the camera's own preview of the file.
    ///
    /// `keptEdge` is the kept develop's long edge, nil where there is none. Where nobody answers `asks`
    /// (the window, where every frame is developed as it arrives) the table reads what it has, as it did.
    static func choose(step: Int, keptEdge: Int?, hasMore: Bool, fullKept: Bool) -> (readsFull: Bool, asks: Bool) {
        if let keptEdge, keptEdge >= step || !hasMore { return (false, false) }
        if hasMore, fullKept { return (true, false) }
        return (false, true)
    }

    /// A texture's bytes with all its mips.
    static func bytes(width: Int, height: Int, mipmapped: Bool, bytesPerPixel: Int = 4) -> Int {
        var w = max(width, 1), h = max(height, 1), total = w * h * bytesPerPixel
        guard mipmapped else { return total }
        while w > 1 || h > 1 {
            w = max(1, w / 2); h = max(1, h / 2)
            total += w * h * bytesPerPixel
        }
        return total
    }

    /// A picture of this shape at a step: its long edge the step.
    static func pixelSize(edge: Int, aspect: Double) -> (width: Int, height: Int) {
        let a = max(aspect, 1e-3)
        return a >= 1 ? (edge, max(1, Int((Double(edge) / a).rounded()))) : (max(1, Int((Double(edge) * a).rounded())), edge)
    }

    /// The bytes a film's texture takes at a step, every mip included, RGBA 8 bits.
    static func bytes(edge: Int, aspect: Double) -> Int {
        let size = pixelSize(edge: edge, aspect: aspect)
        return bytes(width: size.width, height: size.height, mipmapped: true)
    }

    /// What one film needs: its long edge on the screen in pixels, whether it is seen, its shape.
    struct Need: Equatable, Sendable {
        var id: UUID
        var pixels: Double
        var visible: Bool
        var aspect: Double
    }

    /// Every film's step settled under the budget: each at the step it needs, then — while the
    /// total is over — the largest halved, films out of view first, never under the smallest step.
    static func plan(_ needs: [Need], budget: Int) -> [UUID: Int] {
        var edge: [UUID: Int] = [:]
        for n in needs { edge[n.id] = step(for: n.pixels) }
        var sum = needs.reduce(0) { $0 + bytes(edge: edge[$1.id] ?? steps[0], aspect: $1.aspect) }
        while sum > budget {
            let candidates = needs.filter { (edge[$0.id] ?? 0) > steps[0] }
            guard !candidates.isEmpty else { break }
            let hidden = candidates.filter { !$0.visible }
            let pool = hidden.isEmpty ? candidates : hidden
            guard let big = pool.max(by: { bytes(edge: edge[$0.id]!, aspect: $0.aspect) < bytes(edge: edge[$1.id]!, aspect: $1.aspect) })
            else { break }
            let was = edge[big.id]!
            edge[big.id] = was / 2
            sum += bytes(edge: was / 2, aspect: big.aspect) - bytes(edge: was, aspect: big.aspect)
        }
        return edge
    }
}
