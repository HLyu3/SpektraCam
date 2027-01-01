//  RepairOverlay.swift — 修复 over the picture: a ring round every repair, the picked one in the accent with the place it is taken
//  from beside it, and one finger's acts on them: a tap repairs there or picks, a drag moves the picked one or its source, or
//  with 笔画 draws a new one. Two fingers stay the picture's (`PictureTouch`).

import SwiftUI
import UIKit

struct RepairOverlay: View {
    let model: ViewModel
    let fit: PictureFit
    @AppStorage(RepairSettings.line) private var line = false
    @State private var hold: Hold?
    /// The picture as the finger found it: a clone shows its source from this until the film has it.
    @State private var print: CGImage?

    private enum Hold {
        case stroke([MaskPoint])
        case move(RepairSpot, RepairPlace.Grip, from: MaskPoint)
    }

    var body: some View {
        if let place = model.repairPlace(fit) {
            let held = model.editor.repairHeld, spots = spots(held)
            ZStack(alignment: .top) {
                Canvas { ctx, _ in
                    guard !model.showingOriginal else { return }
                    if let held, held.clone == true, let print { Self.preview(held, of: print, place, in: &ctx) }
                    var others = Path()
                    for spot in spots where spot.id != model.editor.repairPicked { others.addPath(Self.outline(place.shape(spot))) }
                    Self.stroke(others, .white.opacity(0.9), in: ctx)
                    if let spot = spots.first(where: { $0.id == model.editor.repairPicked }) { Self.pair(spot, place, in: ctx) }
                    if case .stroke(let points)? = hold {
                        let shape = place.shape(template(points))
                        ctx.stroke(Path { $0.addLines(shape.points) }, with: .color(Color.labRed.opacity(0.5)),
                                   style: StrokeStyle(lineWidth: max(2 * shape.radius, 2), lineCap: .round, lineJoin: .round))
                    }
                }
                .contentShape(Rectangle())
                .touch(PictureTouch(UITapGestureRecognizer()) { _, at in tapped(at, place, spots) })
                .touch(FingerDrag(takes: { fit.rect.contains($0) && (line || holds($0, place, spots) != nil) },
                                    began: { began($0, place, spots) }, moved: { moved($0, place) }, ended: { ended($0) }))
                .accessibilityLabel(String(localized: "修复：点照片上的污点"))
                if hold == nil, let words = words(spots) {
                    Label(words, systemImage: "bandage")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .frame(minHeight: 32)
                        .labGlassNote(in: RoundedRectangle(cornerRadius: 16))
                        .padding(.top, 10).padding(.horizontal, 24)
                        .allowsHitTesting(false)
                        // Long enough to read; at the foot of the panel it was mostly out of sight.
                        .task(id: model.editor.repairNote) {
                            guard model.editor.repairNote != nil, (try? await Task.sleep(for: .seconds(8))) != nil else { return }
                            model.editor.repairNote = nil
                        }
                }
            }
            // The film has it: the look's own repair again.
            .onChange(of: model.renderIdentity) { _, _ in if hold == nil { model.editor.repairHeld = nil } }
            .onChange(of: held == nil) { _, gone in if gone { print = nil } }
        }
    }

    private func words(_ spots: [RepairSpot]) -> String? {
        model.editor.repairFinding ? String(localized: "正在查找…") : model.editor.repairNote
            ?? (!spots.isEmpty ? nil : line ? String(localized: "沿着划痕画一笔") : String(localized: "点一下污点"))
    }

    /// The look's repairs, the held one as the finger has it.
    private func spots(_ held: RepairSpot?) -> [RepairSpot] {
        var list = model.recipe.repairs ?? []
        guard let held else { return list }
        if let i = list.firstIndex(where: { $0.id == held.id }) { list[i] = held } else { list.append(held) }
        return list
    }

    // MARK: the finger

    /// What a finger that comes down at `p` has hold of: the picked repair or its source, else — not while drawing, where a
    /// new stroke may begin on an old one — the repair under it.
    private func holds(_ p: CGPoint, _ place: RepairPlace, _ spots: [RepairSpot]) -> (RepairSpot, RepairPlace.Grip)? {
        if let picked = spots.first(where: { $0.id == model.editor.repairPicked }),
           let grip = place.grip(p, of: picked, reach: line ? 16 : 20, body: !line) { return (picked, grip) }
        return line ? nil : hit(p, place, spots).map { ($0, .repair) }
    }

    /// The repair under `p`, the last made on top.
    private func hit(_ p: CGPoint, _ place: RepairPlace, _ spots: [RepairSpot]) -> RepairSpot? {
        spots.last { let s = place.shape($0); return s.distance(p) <= max(s.radius + 4, 10) }
    }

    private func tapped(_ p: CGPoint, _ place: RepairPlace, _ spots: [RepairSpot]) {
        guard fit.rect.contains(p) else { return }
        if let spot = hit(p, place, spots) {
            model.editor.repairPicked = model.editor.repairPicked == spot.id ? nil : spot.id
            model.editor.repairNote = nil
        } else {
            model.addRepair([place.photo(p)])
        }
    }

    private func began(_ p: CGPoint, _ place: RepairPlace, _ spots: [RepairSpot]) {
        if let (spot, grip) = holds(p, place, spots) {
            hold = .move(spot, grip, from: place.photo(p))
            model.editor.repairPicked = spot.id
            print = spot.clone == true ? model.canvasImage() : nil
        } else {
            hold = .stroke([place.photo(p)])
            model.editor.repairPicked = nil
        }
    }

    private func moved(_ p: CGPoint, _ place: RepairPlace) {
        switch hold {
        case .stroke(var points):
            guard let last = points.last.map(place.view), hypot(p.x - last.x, p.y - last.y) >= 4 else { return }
            let on = CGPoint(x: min(max(p.x, fit.rect.minX), fit.rect.maxX), y: min(max(p.y, fit.rect.minY), fit.rect.maxY))
            let s = place.photo(on)
            points.append(MaskPoint((s.x * 1e5).rounded() / 1e5, (s.y * 1e5).rounded() / 1e5))      // a tenth of a pixel
            hold = .stroke(points)
        case .move(var spot, let grip, let from):
            let by = place.source.offset(from: from, to: place.photo(p))
            if grip == .repair {
                spot = spot.moved(by: by, place.source)
                guard fit.rect.contains(place.shape(spot).anchor) else { return }
            } else {
                let was = spot.shift ?? RepairShift(0, 0)
                var shift = RepairShift(was.dx + by.dx, was.dy + by.dy)
                if spot.clone == true { shift = RepairPass.snapped(shift, source: place.source) }
                // Past the picture's edge it stays where it still fits.
                guard Repairs.fits(spot, shift, place.source, inside: place.inside) else { return }
                spot.shift = shift
            }
            model.editor.repairHeld = spot
        case nil: break
        }
    }

    private func ended(_ kept: Bool) {
        defer { hold = nil }
        switch hold {
        case .stroke(let points) where kept: model.addRepair(points)
        case .move where kept: if let held = model.editor.repairHeld { model.putRepair(held) }
        default: model.editor.repairHeld = nil          // a second finger: the picture's
        }
    }

    /// The stroke under way as the repair it becomes, for its width.
    private func template(_ points: [MaskPoint]) -> RepairSpot {
        let size = UserDefaults.standard.object(forKey: RepairSettings.lineSize) as? Double ?? RepairSettings.restLineSize
        let long = model.repairPlace(fit)?.long ?? 1
        return RepairSpot(centre: points[0], radius: size * long, along: Array(points.dropFirst()))
    }

    // MARK: the drawing

    /// Dark under light: it shows on a white sky and in a black shadow alike.
    private static func stroke(_ path: Path, _ color: Color, width: CGFloat = 1.25, in ctx: GraphicsContext) {
        ctx.stroke(path, with: .color(.black.opacity(0.6)), style: StrokeStyle(lineWidth: width + 1.75, lineCap: .round, lineJoin: .round))
        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private static func outline(_ s: RepairShape) -> Path {
        let r = max(s.radius, 3)
        guard s.points.count > 1 else { return Path(ellipseIn: CGRect(x: s.anchor.x - r, y: s.anchor.y - r, width: 2 * r, height: 2 * r)) }
        return Path { $0.addLines(s.points) }.strokedPath(StrokeStyle(lineWidth: 2 * r, lineCap: .round, lineJoin: .round))
    }

    /// The picked repair in the accent, the place it is taken from in white with a cross, and a line from one to the other.
    private static func pair(_ spot: RepairSpot, _ place: RepairPlace, in ctx: GraphicsContext) {
        let here = place.shape(spot), band = spot.along != nil, a = here.anchor
        if let shift = spot.shift {
            let there = place.shape(spot, by: shift), b = there.anchor, l = hypot(b.x - a.x, b.y - a.y)
            let from = band ? 4 : max(here.radius, 3), to = band ? 6 : max(there.radius, 3)
            if l > from + to + 1 {
                let u = CGPoint(x: (b.x - a.x) / l, y: (b.y - a.y) / l)
                stroke(Path { $0.move(to: CGPoint(x: a.x + u.x * from, y: a.y + u.y * from)); $0.addLine(to: CGPoint(x: b.x - u.x * to, y: b.y - u.y * to)) },
                       .white.opacity(0.8), width: 1, in: ctx)
            }
            stroke(outline(there), .white, width: 1.5, in: ctx)
            stroke(Path {
                $0.move(to: CGPoint(x: b.x - 4, y: b.y)); $0.addLine(to: CGPoint(x: b.x + 4, y: b.y))
                $0.move(to: CGPoint(x: b.x, y: b.y - 4)); $0.addLine(to: CGPoint(x: b.x, y: b.y + 4))
            }, .white, in: ctx)
        }
        stroke(outline(here), Color.labRed, width: 2, in: ctx)
        if band { ctx.fill(Path(ellipseIn: CGRect(x: a.x - 5, y: a.y - 5, width: 10, height: 10)), with: .color(Color.labRed)) }
    }

    /// The clone as it will lie: the picture's own pixels carried from its source, through its soft edge.
    private static func preview(_ spot: RepairSpot, of print: CGImage, _ place: RepairPlace, in ctx: inout GraphicsContext) {
        guard let shift = spot.shift else { return }
        let here = place.shape(spot), there = place.shape(spot, by: shift), feather = spot.feather ?? RepairDefaults.feather
        ctx.drawLayer { layer in
            layer.opacity = spot.opacity ?? RepairDefaults.opacity
            layer.clipToLayer { edge(here, feather: feather, in: &$0) }
            layer.draw(Image(decorative: print, scale: 1),
                       in: place.fit.rect.offsetBy(dx: here.anchor.x - there.anchor.x, dy: here.anchor.y - there.anchor.y))
        }
    }

    /// `RepairPass.coverage` as a mask: a radial gradient for a disc, bands one in another for a stroke.
    private static func edge(_ s: RepairShape, feather: Double, in mask: inout GraphicsContext) {
        let R = Double(s.radius), n = 12
        func cover(_ d: Double) -> Double { RepairPass.coverage(d, radius: R, feather: feather) }
        guard s.points.count > 1 else {
            let reach = R + 0.5, c = s.anchor
            let stops = (0...n).map { let u = Double($0) / Double(n); return Gradient.Stop(color: .white.opacity(cover(u * reach)), location: u) }
            mask.fill(Path(ellipseIn: CGRect(x: c.x - reach, y: c.y - reach, width: 2 * reach, height: 2 * reach)),
                      with: .radialGradient(Gradient(stops: stops), center: c, startRadius: 0, endRadius: reach))
            return
        }
        let line = Path { $0.addLines(s.points) }
        var under = 0.0
        for i in stride(from: n, through: 1, by: -1) {
            // From the outside in, each brings what is under it up to the coverage at its middle.
            let want = cover(R * (Double(i) - 0.5) / Double(n)), more = under < 1 ? (want - under) / (1 - under) : 0
            guard more > 0 else { continue }
            mask.stroke(line, with: .color(.white.opacity(more)),
                        style: StrokeStyle(lineWidth: 2 * R * Double(i) / Double(n), lineCap: .round, lineJoin: .round))
            under = want
        }
    }
}
