//  LightTableModel.swift — the light table's films, where they lie, and the view onto them.
//
//  RFC-045. The website's light table (spektralab.app/lighttable, `src/lightpad/table.js` in the
//  website repository at `9875092`) ported to the host: an A4 light pad seen straight down,
//  measured in millimetres, with the library's frames lying on it at their true size. This file is
//  the part of `table.js` that is arithmetic — the pad's numbers, the pile, placing, turning and
//  settling, the portrait turn (and, the host's own, the table's three sizes and the glide between
//  them, `relayout`, `TableGlide`), hit testing, the view's zoom and clamp, and the easing of what is
//  shown towards where things are — **ported statement for statement**, so a film put down on the
//  host lies where the website would put it. Names follow the website's where it has one (`settle`,
//  `freeSpot`, `keepOn`, `extent`, `lying`, `toFront`, `orient`, `clampAxis`, `zoomAt`); a comment
//  says where a statement differs and why.
//
//  Units are the website's: millimetres on the table, x to the right and y **up**, (0, 0) the middle
//  of the lit area; points on the screen, y down, as a UIView has them (the website's CSS pixels).
//  Angles are radians, counter-clockwise on the table, any value — a film turned twice round is
//  turned twice round, and the shown angle takes the shortest way to it.
//
//  Pure Swift, `Codable`, no Metal and no UIKit: `tools/lighttable_selftest.swift` compiles it on a
//  Mac with the film layout and holds it against the website's own numbers.
//
//  **What is not here, on purpose.** The website's tray (the photos waiting off the table), its
//  "What was it shot on?" menu and `formats.js`' guessing of a size from a picture's shape: on the
//  host a frame is the library's and knows its own size (`LightTableSizing`). The website's Click
//  tool (pick a film up, click again to put it down) is a mouse's answer to a trackpad; on the host
//  a finger drags. Its corner-turning with the mouse is two fingers here, as the website does it on
//  a touch screen.

import CoreGraphics
import Foundation

// MARK: - the table's numbers

/// The website's constants, `table.js` lines 34–50 and `table-gl.js`' loupe, by the same names.
enum LightTable {
    /// The lit area, ISO 216 A4 landscape: 297 × 210 mm, √2 : 1.
    static let a4 = CGSize(width: 297, height: 210)
    /// The aluminium frame round it, mm.
    static let rim = 2.6
    /// The lit area's corner radius, mm.
    static let corner = 3.0
    /// Desk in view round the frame when the table fits the window, mm.
    static let desk = 5.0
    /// The scale's band along the top and left edges, which placing keeps clear of, mm.
    static let clear = 10.0
    /// Between films placed for the user, mm.
    static let gap = 3.0
    /// The quad beyond a film's cut edge, for its anti-aliasing, mm.
    static let pad = 0.8
    static let zoomMax = 8.0
    /// As many films as the table holds (the owner, 2026-10-17: "the maximum allowed images onto
    /// the table is simply 99"), and as many as the scale knows to hide under: the pad shader's
    /// uniform arrays, 3 + 2 × 99 float4s = 3,216 bytes, inside `setFragmentBytes`' 4 KB. A 100th
    /// film is refused.
    static let films = 99

    /// A film's shadow lying on the diffuser (`REST`), and held a few millimetres above it
    /// (`LIFT`): offset x, y, blur, alpha.
    struct Shadow: Equatable, Sendable { var x, y, blur, alpha: Double }
    static let rest = Shadow(x: 0.5, y: -1.1, blur: 2.4, alpha: 0.16)
    static let lift = Shadow(x: 2.4, y: -4.6, blur: 6.5, alpha: 0.2)

    static let quarter = Double.pi / 2
    static let deg = Double.pi / 180
    /// A free turn settles square within `snap` of a quarter turn — `snapTouch` under fingers — and
    /// goes in `step`s where the website's shift key asks for them.
    static let snap = 4 * deg
    static let snapTouch = 7 * deg
    static let step = 15 * deg

    /// The loupe's magnification (`MAG`), and the half-extent of what it is shown, in lens radii
    /// (`LENS_PAD`): a little past the lens, for the refraction at its rim.
    /// The loupe's magnification (this app lets the page change it: 2, 3, 5, 8).
    nonisolated(unsafe) static var mag = 3.0
    /// This app: the immersive loupe (a long press) — the lens nearly as wide as the view, the table round it dark.
    nonisolated(unsafe) static var bigLens = false
    static let lensPad = 1.5

    /// JavaScript's `Math.round`: halves go up, towards +∞. Swift's `rounded()` takes them away from
    /// zero, which differs on a negative half (−2.5 → −2 here, −3 there); a turn of −135° settles to
    /// a different quarter by it. Every rounding the website does goes through this.
    static func jsRound(_ v: Double) -> Double { (v + 0.5).rounded(.down) }

    /// An angle settled square when it comes near a quarter turn, or to 15° steps (`settle`).
    static func settle(_ a: Double, steps: Bool = false, snap: Double = LightTable.snap) -> Double {
        if steps { return jsRound(a / step) * step }
        let q = jsRound(a / quarter) * quarter
        return abs(a - q) < snap ? q : a
    }

    /// The website's `unwind`: an angle step brought into −π…π, so a turn that crosses atan2's seam
    /// keeps counting the same way.
    static func unwind(_ d: Double) -> Double { d - jsRound(d / (2 * .pi)) * 2 * .pi }

    /// Degrees as a person reads them: −180 to 180, a decimal only off the square (`degrees`).
    static func degrees(_ a: Double) -> String {
        var d = (((a / deg) + 180).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) - 180
        if abs(d + 180) < 1e-6 { d = 180 }
        let r = jsRound(d * 10) / 10
        return r == r.rounded() ? "\(Int(r))°" : String(format: "%.1f°", r)
    }

    /// Millimetres as the website writes a size: one decimal.
    static func mm(_ v: Double) -> String { String(format: "%.1f", jsRound(v * 10) / 10) }

    /// The lit area's half size, mm, at a paper size: landscape, or turned to portrait.
    static func half(_ paper: LightTablePaper = .a4, portrait: Bool) -> CGSize {
        let s = paper.size
        return portrait ? CGSize(width: s.height / 2, height: s.width / 2) : CGSize(width: s.width / 2, height: s.height / 2)
    }
}

/// The table's size (the owner, 2026-10-19: "not many people have that many images to be put onto a
/// lighttable, so we're adding A5 and A6"): ISO 216, each half the one before, √2 : 1. The website's
/// table is A4 only. A film keeps its own millimetres on every size, so on a smaller table it lies
/// larger in the view: the table is fitted to the view, the films are not.
enum LightTablePaper: String, Codable, CaseIterable, Identifiable, Sendable {
    case a4 = "a4", a5 = "a5", a6 = "a6"

    var id: String { rawValue }
    /// Its name, as printed on a box of paper: "A4".
    var name: String { rawValue.uppercased() }
    /// Landscape, mm: 297 × 210, 210 × 148, 148 × 105.
    var size: CGSize {
        switch self {
        case .a4: LightTable.a4
        case .a5: CGSize(width: 210, height: 148)
        case .a6: CGSize(width: 148, height: 105)
        }
    }
}

// MARK: - a film

/// One library frame on (or off) the table. `size` is the frame's own, in millimetres, as its
/// picture lies unturned (`LightTableSizing`): never stored as the truth — it is the library's, and
/// read again whenever the frame changes. `x, y, rot` are where the film **is to be**; what the
/// screen shows eases towards them (`LightTableShown`).
struct LightTableItem: Codable, Identifiable, Equatable, Sendable {
    /// The library frame's own id: a frame lies on the table once.
    var id: UUID
    var size: CGSize
    var x = 0.0
    var y = 0.0
    /// Radians, any angle.
    var rot = 0.0
    var on = false

    var w: Double { Double(size.width) }
    var h: Double { Double(size.height) }

    /// Its nearest quarter turn, 0–3 (`quarter`).
    var quarter: Int {
        let q = Int(LightTable.jsRound(rot / LightTable.quarter)) % 4
        return (q + 4) % 4
    }
    /// Its width and height as it lies, by that quarter (`lying`).
    var lying: CGSize { quarter & 1 == 1 ? CGSize(width: h, height: w) : CGSize(width: w, height: h) }
    /// The box it takes up on the table at its own angle (`extent`).
    var extent: CGSize {
        let c = abs(cos(rot)), n = abs(sin(rot))
        return CGSize(width: w * c + h * n, height: w * n + h * c)
    }
    var centre: CGPoint { CGPoint(x: x, y: y) }
}

// MARK: - the table

/// The films and their pile. `order` is the pile on the table, bottom to top: the film last put
/// down, moved or turned lies on top, takes a touch first, and casts its shadow on the ones below.
/// `items` holds every frame the table has been given, on it or taken off it (the website's tray,
/// without a tray: a film taken off waits to be put back, where it is found by its frame).
struct LightTableModel: Codable, Equatable, Sendable {
    var items: [LightTableItem] = []
    var order: [UUID] = []
    /// The table turned to portrait. On the host it is the person's choice, never the host's own
    /// way up (the owner, 2026-10-19: "does not read from the reference device's orientation but is
    /// selection-based only"); the website turns its table by its window's shape.
    private(set) var portrait = false
    private(set) var paper = LightTablePaper.a4
    /// The order Tidy Up last laid the films in, while they still lie as it laid them: a table
    /// turned or resized then is tidied again, in the same order, for its new shape. Anything that
    /// moves, turns, puts down or takes off a film forgets it.
    var tidied: [UUID]?

    init() {}

    var half: CGSize { LightTable.half(paper, portrait: portrait) }
    var isFull: Bool { order.count >= LightTable.films }
    /// The films on the table, bottom to top.
    var pile: [LightTableItem] { order.compactMap { item($0) } }

    func item(_ id: UUID) -> LightTableItem? { items.first { $0.id == id } }
    func index(_ id: UUID) -> Int? { items.firstIndex { $0.id == id } }

    // MARK: placing

    /// The free spot nearest `at` where a `w × h` film lies clear of the scale and of `others` (the
    /// films on the table, unless told otherwise): `freeSpot`. The grid search walks 2.5 mm steps
    /// from the band's corner, by the same accumulation the website's loop makes.
    func freeSpot(_ w: Double, _ h: Double, _ at: CGPoint, others: [LightTableItem]? = nil) -> CGPoint {
        let half = self.half
        let x0 = -half.width + LightTable.clear + w / 2, x1 = half.width - LightTable.gap - w / 2
        let y0 = -half.height + LightTable.gap + h / 2, y1 = half.height - LightTable.clear - h / 2
        let fx = Self.clamp(at.x, min(x0, x1), max(x0, x1)), fy = Self.clamp(at.y, min(y0, y1), max(y0, y1))
        if x0 > x1 || y0 > y1 { return CGPoint(x: fx, y: fy) }
        let boxes = (others ?? pile).map { o -> (Double, Double, Double, Double) in
            let e = o.extent
            return (o.x, o.y, e.width / 2 + LightTable.gap, e.height / 2 + LightTable.gap)
        }
        func free(_ x: Double, _ y: Double) -> Bool {
            boxes.allSatisfy { b in abs(x - b.0) >= b.2 + w / 2 || abs(y - b.1) >= b.3 + h / 2 }
        }
        if free(fx, fy) { return CGPoint(x: fx, y: fy) }
        var best: CGPoint?
        var bd = Double.infinity
        var y = y0
        while y <= y1 {
            var x = x0
            while x <= x1 {
                let d = (x - at.x) * (x - at.x) + (y - at.y) * (y - at.y)
                if d < bd && free(x, y) { bd = d; best = CGPoint(x: x, y: y) }
                x += 2.5
            }
            y += 2.5
        }
        return best ?? CGPoint(x: fx, y: fy)
    }

    /// Where a film overlaps the films on the table least, on the light, in 5 mm steps; nearest `at`
    /// among equals. `place`'s way when `freeSpot` finds no free spot. Each overlap counts by its
    /// square, so a film overlaps several a little rather than one whole: on a full table, lying
    /// square on one film is less overlap than a corner of three, and would hide it.
    func leastCovered(_ it: LightTableItem, _ at: CGPoint, others: [LightTableItem]? = nil) -> CGPoint {
        let e = it.extent, half = self.half, others = others ?? pile
        let rx = max(0, half.width - e.width / 2), ry = max(0, half.height - e.height / 2)
        var best = CGPoint(x: Self.clamp(at.x, -rx, rx), y: Self.clamp(at.y, -ry, ry)), least = Double.infinity, near = Double.infinity
        var c = it
        var y = -ry
        while y <= ry + 1e-9 {
            var x = -rx
            while x <= rx + 1e-9 {
                c.x = x; c.y = y
                let o = others.reduce(0.0) { let a = Self.overlap(c, $1); return $0 + a * a }
                let d = (x - at.x) * (x - at.x) + (y - at.y) * (y - at.y)
                if o < least - 1e-6 || (abs(o - least) <= 1e-6 && d < near) { least = o; near = d; best = CGPoint(x: x, y: y) }
                x += 5
            }
            y += 5
        }
        return best
    }

    /// All of it on the light: off the box a film would read the frame through itself (`keepOn`).
    func keptOn(_ it: LightTableItem) -> LightTableItem {
        var it = it
        let e = it.extent, half = self.half
        it.x = Self.clamp(it.x, min(0, -half.width + e.width / 2), max(0, half.width - e.width / 2))
        it.y = Self.clamp(it.y, min(0, -half.height + e.height / 2), max(0, half.height - e.height / 2))
        return it
    }

    /// What the table remembered of a film: its centre, its angle, and the table it lay on then —
    /// which way it was turned (the website's `kept`) and its size.
    struct Kept: Codable, Equatable, Sendable {
        var x: Double
        var y: Double
        var rot: Double
        var portrait: Bool
        var paper = LightTablePaper.a4
    }

    /// A film's centre carried from a table of half size `was` to one of half size `now`, each
    /// axis in proportion to the room it has there: from the middle to the furthest its centre can
    /// go with all of it on the light (`keepOn`'s limit). A film at an edge stays at that edge, one
    /// in the middle stays in the middle, and films keep their order along each axis; carried there
    /// and back, a film is where it was. (The website scales by the lit area alone, which can put a
    /// film near an edge partly off a smaller table.)
    static func carried(_ it: LightTableItem, from was: CGSize, to now: CGSize) -> CGPoint {
        // the same table: exactly where it lay, not where a division and a product round it to
        guard was != now else { return it.centre }
        let e = it.extent
        func axis(_ v: Double, _ a: Double, _ b: Double, _ size: Double) -> Double {
            let r0 = a - size / 2, r1 = b - size / 2
            guard r0 > 1e-9 else { return 0 }
            return clamp(v / r0, -1, 1) * max(0, r1)
        }
        return CGPoint(x: axis(it.x, was.width, now.width, e.width), y: axis(it.y, was.height, now.height, e.height))
    }

    /// The films on the table carried to a table of half size `now` **as one arrangement**: what
    /// the person laid out keeps its shape. Along each axis the arrangement — the box round all its
    /// films — is carried in proportion to the room it has, as `carried` carries one film, and
    /// keeps its own millimetres while it fits: a group in the middle of A4 is the same group in
    /// the middle of A6, not spread to the corners of a larger table or squeezed for nothing. Only
    /// along an axis it does not fit are the films' centres drawn together, all by the same share,
    /// until it does. Order along each axis is kept; carried there and back with room, a table is
    /// as it was.
    static func carried(_ films: [LightTableItem], from was: CGSize, to now: CGSize) -> [UUID: CGPoint] {
        guard was != now, !films.isEmpty else { return Dictionary(films.map { ($0.id, $0.centre) }, uniquingKeysWith: { a, _ in a }) }
        // one axis: the centres `c` and the films' extents `e` along it, the room's half then and now
        func axis(_ c: [Double], _ e: [Double], _ r0: Double, _ r1: Double) -> [Double] {
            let lo = zip(c, e).map { $0 - $1 / 2 }.min()!, hi = zip(c, e).map { $0 + $1 / 2 }.max()!
            let span = hi - lo, mid = (lo + hi) / 2
            let cs = c.max()! - c.min()!, beyond = span - cs
            let k = span <= 2 * r1 || cs < 1e-9 ? 1 : max(0, 2 * r1 - beyond) / cs
            let span1 = cs * k + beyond
            let f0 = r0 - span / 2, f1 = max(0, r1 - span1 / 2)
            let mid1 = f0 > 1e-9 ? clamp(mid / f0, -1, 1) * f1 : 0
            return c.map { mid1 + ($0 - mid) * k }
        }
        let e = films.map(\.extent)
        let xs = axis(films.map(\.x), e.map { Double($0.width) }, was.width, now.width)
        let ys = axis(films.map(\.y), e.map { Double($0.height) }, was.height, now.height)
        var out: [UUID: CGPoint] = [:]
        for (i, it) in films.enumerated() { out[it.id] = CGPoint(x: xs[i], y: ys[i]) }
        return out
    }

    /// Onto the table (`place`): at the free spot nearest `at`, square; or where it lay last time
    /// (`kept`), its place carried to the table as it is now (`carried`). A film already on the
    /// table comes to the top. False when the table already holds `LightTable.films` films.
    @discardableResult
    mutating func place(_ id: UUID, size: CGSize, at: CGPoint? = nil, kept: Kept? = nil) -> Bool {
        if order.contains(id) { setSize(id, size); toFront(id); return true }
        guard !isFull else { return false }
        tidied = nil
        var it = item(id) ?? LightTableItem(id: id, size: size)
        it.size = size
        if let kept {
            it.rot = kept.rot
            it.x = kept.x; it.y = kept.y
            let p = Self.carried(it, from: LightTable.half(kept.paper, portrait: kept.portrait), to: half)
            it.x = p.x; it.y = p.y
            it = keptOn(it)
        } else {
            it.rot = 0
            let l = it.lying
            var p = freeSpot(l.width, l.height, at ?? .zero)
            it.x = p.x; it.y = p.y
            // No free spot left (the table holds 99 since 2026-10-17; the website's 48 rarely ran out):
            // not on the middle, where every film after would land on the same place, but where it
            // overlaps the films already down least, nearest `at` among equals.
            if pile.contains(where: { Self.overlap(it, $0) > 0 }) {
                p = leastCovered(it, at ?? .zero)
                it.x = p.x; it.y = p.y
            }
        }
        it.on = true
        put(it)
        order.append(id)
        return true
    }

    /// Off the table (`takeOff`): it waits, with its place forgotten, to be put back.
    mutating func takeOff(_ id: UUID) {
        guard let i = index(id), items[i].on else { return }
        items[i].on = false
        order.removeAll { $0 == id }
        tidied = nil
    }

    /// Out of the table for good: the library let go of its frame.
    mutating func forget(_ id: UUID) {
        if index(id) != nil { tidied = nil }
        items.removeAll { $0.id == id }
        order.removeAll { $0 == id }
    }

    /// To the top of the pile: a film put down, moved, turned or resized (`toFront`).
    mutating func toFront(_ id: UUID) {
        guard order.last != id, order.contains(id) else { return }
        order.removeAll { $0 == id }
        order.append(id)
    }

    /// The frame's size, read again from the library (a format changed, Film Edge turned on):
    /// `setFormat`'s part of it. A film on the table is kept on the light.
    mutating func setSize(_ id: UUID, _ size: CGSize) {
        guard let i = index(id), items[i].size != size else { return }
        items[i].size = size
        tidied = nil
        if items[i].on { items[i] = keptOn(items[i]) }
    }

    /// A quarter turn from wherever it is — `dir` −1 to the right, 1 to the left — as Photoshop's
    /// Rotate 90° (`turn`). A turned film may now reach past the light: its centre comes back in.
    mutating func turnQuarter(_ id: UUID, dir: Int = -1) {
        guard let i = index(id), items[i].on else { return }
        tidied = nil
        items[i].rot += Double(dir) * LightTable.quarter
        items[i] = keptOn(items[i])
        toFront(id)
    }

    /// Its angle, already settled by whoever turns it (a gesture holds the turn it began from).
    mutating func setRotation(_ id: UUID, _ rot: Double) {
        guard let i = index(id), items[i].on else { return }
        if items[i].rot != rot { tidied = nil }
        items[i].rot = rot
    }

    /// Its centre, as a finger carries it: kept on the light (`g.it.x = …; keepOn`).
    mutating func moveTo(_ id: UUID, _ p: CGPoint, keepOn: Bool = true) {
        guard let i = index(id), items[i].on else { return }
        if items[i].x != p.x || items[i].y != p.y { tidied = nil }
        items[i].x = p.x
        items[i].y = p.y
        if keepOn { items[i] = keptOn(items[i]) }
    }

    /// Moved by so many millimetres (the website's arrow keys: `it.x += step; keepOn`).
    mutating func move(_ id: UUID, by d: CGVector) {
        guard let it = item(id), it.on else { return }
        moveTo(id, CGPoint(x: it.x + d.dx, y: it.y + d.dy))
    }

    /// Kept on the light after a turn let go of (`turned`).
    mutating func keepOn(_ id: UUID) {
        guard let i = index(id), items[i].on else { return }
        items[i] = keptOn(items[i])
    }

    /// The table turned to portrait or back (`orient`): `relayout` at the size it has.
    mutating func orient(portrait p: Bool) { relayout(paper: paper, portrait: p) }

    /// The table at another size, or turned the other way (the page's Size and Orientation
    /// buttons; the website only turns, by its window's shape). **No film is left out, taken off
    /// or lost off the light**, whatever the new table's size:
    ///
    /// - **A table Tidy Up laid out**, and not touched since (`tidied`), is tidied again in the same
    ///   order, for its new shape: its rows stay rows.
    /// - **Any other table:** the films are carried as one arrangement (`carried(_:from:to:)`): it
    ///   keeps its shape and its millimetres where it fits, is carried in proportion to its room so
    ///   what lay at the top left still does, and is drawn together only along an axis it no
    ///   longer fits. Then, bottom of the pile first, a film carried over a film it was clear of
    ///   before goes to the free spot nearest its carried place, clear of those films
    ///   (`freeSpot`); with no free spot left
    ///   (a small table, many films), where it overlaps them least (`leastCovered`). Films that lay
    ///   over each other before may still: an arrangement the person made is kept, not pulled
    ///   apart. A table with room turned and turned back is as it was. The pile keeps its order.
    ///
    /// Films off the table, waiting, are carried too, so one put back lies where it would have.
    mutating func relayout(paper newPaper: LightTablePaper, portrait p: Bool) {
        guard newPaper != paper || p != portrait else { return }
        let was = half, before = pile
        // which films lay over which before
        var over: [UUID: Set<UUID>] = [:]
        for (i, a) in before.enumerated() {
            for b in before[(i + 1)...] where Self.overlap(a, b) > 1e-6 {
                over[a.id, default: []].insert(b.id)
                over[b.id, default: []].insert(a.id)
            }
        }
        paper = newPaper
        portrait = p
        let now = half
        let to = Self.carried(before, from: was, to: now)
        for var it in items where !it.on {
            let c = Self.carried(it, from: was, to: now)
            it.x = c.x; it.y = c.y
            put(it)
        }
        if let ids = tidied { tidy(ids); return }
        var laid: [LightTableItem] = []
        for var it in before {
            let c = to[it.id] ?? it.centre
            it.x = c.x; it.y = c.y
            it = keptOn(it)
            let clear = laid.filter { !(over[it.id]?.contains($0.id) ?? false) }
            if clear.contains(where: { Self.overlap(it, $0) > 1e-6 }) {
                let e = it.extent
                let spot = freeSpot(e.width, e.height, c, others: clear)
                var q = it
                q.x = spot.x; q.y = spot.y
                if clear.contains(where: { Self.overlap(q, $0) > 1e-6 }) {
                    let least = leastCovered(it, c, others: clear)
                    q.x = least.x; q.y = least.y
                }
                it = keptOn(q)
            }
            put(it)
            laid.append(it)
        }
    }
}
