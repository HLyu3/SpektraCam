//  LightTableLayout.swift — the table's layout engine (pure Swift, no UI): Tidy Up's grid, random and scatter,
//  and which film is under a point. Split out of LightTableModel.swift (2026-12-03).

import CoreGraphics
import Foundation

extension LightTableModel {
    // MARK: tidying

    /// **Tidy Up** (design/lighttable, the designer's proposal 5, accepted 2026-10-17; the website has
    /// none): every film on the table laid square — each keeps its quarter turn, loses the rest — in
    /// rows in the order given (the frames' capture order), each row centred across the light and the
    /// rows together centred down it, clear of the scale's band, `LightTable.gap` × 2 between films.
    /// The pile becomes that order, the last on top.
    ///
    /// **When they do not all fit** (the owner, 2026-10-17: "both random and 整理 would have to accept
    /// overlaps when there has to be overlap") no film is refused or left out. The rows close up the
    /// way slides are fanned on a light box: each film's step along its row is shortened by a share
    /// `f`, and each row's step down the light by a share `g`, so every film's top left corner shows
    /// and the overlap is spread evenly over the table. `f` is the one (in 5 % steps) whose rows let
    /// the smaller of the two shares be largest; the rows then hang from their tops, so a short film
    /// in a tall row is not lost under the next row.
    mutating func tidy(_ ids: [UUID]) {
        let half = self.half, space = 2 * LightTable.gap
        let left = -half.width + LightTable.clear, right = half.width - LightTable.gap
        let top = half.height - LightTable.clear, bottom = -half.height + LightTable.gap
        let across = right - left, down = top - bottom
        var queue: [LightTableItem] = []
        for id in ids where order.contains(id) {
            guard var it = item(id), !queue.contains(where: { $0.id == id }) else { continue }
            it.rot = LightTable.jsRound(it.rot / LightTable.quarter) * LightTable.quarter
            queue.append(it)
        }
        for id in order where !queue.contains(where: { $0.id == id }) {
            if var it = item(id) { it.rot = LightTable.jsRound(it.rot / LightTable.quarter) * LightTable.quarter; queue.append(it) }
        }
        // The rows at a step share `f` along them: as many films as reach no further than the light.
        func pack(_ f: Double) -> [[LightTableItem]] {
            var rows: [[LightTableItem]] = []
            var row: [LightTableItem] = [], reach = 0.0
            for it in queue {
                if let prev = row.last {
                    let at = reach + f * (prev.lying.width + space)
                    if at + it.lying.width <= across + 1e-9 { row.append(it); reach = at; continue }
                    rows.append(row)
                }
                row = [it]
                reach = 0
            }
            if !row.isEmpty { rows.append(row) }
            return rows
        }
        func heights(_ rows: [[LightTableItem]]) -> [Double] { rows.map { $0.map(\.lying.height).max() ?? 0 } }
        // The share of each row's step down the light that lets the last row end on the light, 1 at most.
        func fit(_ rows: [[LightTableItem]]) -> Double {
            let h = heights(rows)
            let steps = h.dropLast().reduce(0) { $0 + $1 + space }
            guard let last = h.last, steps > 0 else { return 1 }
            return min(1, max(0, down - last) / steps)
        }
        var f = 1.0
        if fit(pack(1)) < 1 {
            var best = fit(pack(1)), t = 0.95
            while t >= 0.2 - 1e-9 {
                let score = min(t, fit(pack(t)))
                if score > best + 1e-9 { best = score; f = t }
                t -= 0.05
            }
        }
        let rows = pack(f), h = heights(rows), g = fit(rows), fanned = g < 1 || f < 1
        let used = h.dropLast().reduce(0) { $0 + g * ($1 + space) } + (h.last ?? 0)
        var rowTop = (top + bottom) / 2 + used / 2
        var laid: [LightTableItem] = []
        for (r, row) in rows.enumerated() {
            var steps: [Double] = []
            var reach = 0.0
            for (i, it) in row.enumerated() {
                if i > 0 { reach += f * (row[i - 1].lying.width + space) }
                steps.append(reach + it.lying.width / 2)
            }
            let lastWidth = Double(row.last?.lying.width ?? 0)
            let x0 = (left + right) / 2 - (reach + lastWidth) / 2
            for (i, var it) in row.enumerated() {
                it.x = x0 + steps[i]
                it.y = fanned ? rowTop - it.lying.height / 2 : rowTop - h[r] / 2
                laid.append(it)
            }
            rowTop -= g * (h[r] + space)
        }
        for it in laid { put(keptOn(it)) }
        order = laid.map(\.id)
        tidied = order
    }

    /// **Random** (随机; the owner, 2026-10-19: "the new 随机 is the more aligned version with no
    /// rotations and acts like how the first time the user puts images onto the light table, but
    /// have different random seeds everytime"): every film laid down again the way a film is first
    /// put on the table (`place`) — square (no turn at all), at the free spot nearest where it is
    /// aimed, clear of the scale's band and `LightTable.gap` from the films already down — but each
    /// aimed at a random point on the light, the films in a random order. Where no free spot is
    /// left, a film goes where it overlaps the others least (`leastCovered`), as `place` does; none
    /// is refused or left out, all of each lies on the light. `seed` decides it, so one seed always
    /// gives the same table; the page gives a new seed every time. The last laid lies on top.
    ///
    /// Aimed at random points, the films can leave no free spot for the last few where an
    /// arrangement with room for all exists (six 135 films on A6): up to twelve arrangements are
    /// tried, each from the same seed's sequence, and the first where every film found a free spot
    /// is kept — or, on a table too full for that, the one with the fewest that did not, then the
    /// least overlap.
    mutating func random(seed: UInt64) {
        var rng = LightTableRandom(seed: seed)
        let half = self.half
        var best: [LightTableItem] = [], least = (crowded: Int.max, over: Double.infinity)
        // A table the films cannot all lie apart on (their areas with their gaps past 60 % of the
        // light) is not tried again: every try would be crowded, and each costs a search per film.
        let room = pile.reduce(0.0) { $0 + ($1.w + LightTable.gap) * ($1.h + LightTable.gap) } <= 0.6 * 4 * half.width * half.height
        for _ in 0..<(room ? 12 : 1) {
            var ids = order
            for i in stride(from: ids.count - 1, to: 0, by: -1) { ids.swapAt(i, Int(rng.next() % UInt64(i + 1))) }
            var laid: [LightTableItem] = [], over = 0.0, crowded = 0
            for id in ids {
                guard var it = item(id) else { continue }
                it.rot = 0
                let at = CGPoint(x: (2 * rng.unit() - 1) * max(0, half.width - it.w / 2), y: (2 * rng.unit() - 1) * max(0, half.height - it.h / 2))
                var p = freeSpot(it.w, it.h, at, others: laid)
                it.x = p.x; it.y = p.y
                // no free spot: `freeSpot` gives back the point asked for, which may lie over a film
                // or within its 3 mm
                let free = laid.allSatisfy { o in
                    abs(it.x - o.x) >= (it.w + o.w) / 2 + LightTable.gap - 1e-9 || abs(it.y - o.y) >= (it.h + o.h) / 2 + LightTable.gap - 1e-9
                }
                if !free {
                    crowded += 1
                    if laid.contains(where: { Self.overlap(it, $0) > 0 }) {
                        p = leastCovered(it, at, others: laid)
                        it.x = p.x; it.y = p.y
                    }
                }
                it = keptOn(it)
                over += laid.reduce(0.0) { let a = Self.overlap(it, $1); return $0 + a * a }
                laid.append(it)
            }
            if crowded < least.crowded || (crowded == least.crowded && over < least.over) { least = (crowded, over); best = laid }
            if crowded == 0 { break }
        }
        for it in best { put(it) }
        order = best.map(\.id)
        tidied = nil
    }

    /// The small turn Scatter gives each film about its own quarter, either way.
    static let scatterTurn = 9 * LightTable.deg

    /// **Scatter** (打乱; the owner, 2026-10-17: "a '随机' feature … each time one different random
    /// seed is used", renamed 打乱 on 2026-10-19 when the aligned `random` took 随机): every film
    /// on the table scattered as if dropped on the light box — each to a
    /// random place on the light, turned a little (±9°) about the quarter it lies at, the pile in a
    /// random order. `seed` decides the scatter, so one seed always gives the same table; the page
    /// gives a new seed each time (never the body's). Each film tries eight random places and takes
    /// the one that overlaps the films dropped before it least (each overlap by its square, as in
    /// `leastCovered`), so the films spread out while there
    /// is room and overlap where there is not. None is refused or left out, and all of each lies on
    /// the light (`keepOn`).
    mutating func scatter(seed: UInt64) {
        var rng = LightTableRandom(seed: seed)
        var ids = order
        for i in stride(from: ids.count - 1, to: 0, by: -1) { ids.swapAt(i, Int(rng.next() % UInt64(i + 1))) }
        let half = self.half
        var laid: [LightTableItem] = []
        for id in ids {
            guard var it = item(id) else { continue }
            it.rot = LightTable.jsRound(it.rot / LightTable.quarter) * LightTable.quarter + (2 * rng.unit() - 1) * Self.scatterTurn
            let e = it.extent
            let rx = max(0, half.width - e.width / 2), ry = max(0, half.height - e.height / 2)
            var best = it, least = Double.infinity
            for _ in 0..<8 {
                var c = it
                c.x = (2 * rng.unit() - 1) * rx
                c.y = (2 * rng.unit() - 1) * ry
                let o = laid.reduce(0.0) { let a = Self.overlap(c, $1); return $0 + a * a }
                if o < least { least = o; best = c }
            }
            laid.append(keptOn(best))
        }
        for it in laid { put(it) }
        order = laid.map(\.id)
        tidied = nil
    }

    /// The area two films' boxes on the table share, mm² (by their `extent`s).
    static func overlap(_ a: LightTableItem, _ b: LightTableItem) -> Double {
        let ea = a.extent, eb = b.extent
        let w = min(a.x + ea.width / 2, b.x + eb.width / 2) - max(a.x - ea.width / 2, b.x - eb.width / 2)
        let h = min(a.y + ea.height / 2, b.y + eb.height / 2) - max(a.y - ea.height / 2, b.y - eb.height / 2)
        return max(0, w) * max(0, h)
    }

    // MARK: touching

    /// The film under a table point, top first (`hit`): within its turned rectangle and half a
    /// millimetre round it. `shown` gives the film as it is drawn this moment, where a film is on its
    /// way somewhere (the website tests what is shown); nil tests where each one is to be.
    func hit(_ p: CGPoint, shown: ((UUID) -> (centre: CGPoint, angle: Double, size: CGSize)?)? = nil) -> UUID? {
        for id in order.reversed() {
            guard let it = item(id) else { continue }
            let s = shown?(id) ?? (it.centre, it.rot, it.size)
            let dx = p.x - s.centre.x, dy = p.y - s.centre.y, c = cos(s.angle), sn = sin(s.angle)
            if abs(dx * c + dy * sn) <= s.size.width / 2 + 0.5 && abs(-dx * sn + dy * c) <= s.size.height / 2 + 0.5 { return id }
        }
        return nil
    }

    /// The website's `onLight`: a table point on the lit area or its frame.
    func onLight(_ p: CGPoint) -> Bool {
        abs(p.x) <= half.width + LightTable.rim && abs(p.y) <= half.height + LightTable.rim
    }

    mutating func put(_ it: LightTableItem) {
        if let i = index(it.id) { items[i] = it } else { items.append(it) }
    }

    static func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double { min(b, max(a, v)) }
}
