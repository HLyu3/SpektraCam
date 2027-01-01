//  CropScreen.swift — the full-screen crop and straighten page.

import SwiftUI

struct CropScreen: View {
    let image: UIImage
    let onDone: (FrameCrop) -> Void
    let onCancel: () -> Void
    @State var crop: FrameCrop
    /// How the picture is shown turned, as Photos does it: a screen mirror (`flip`) of a clockwise turn (`spin`,
    /// degrees, summed so a turn animates the short way). Kept equal to the crop's turns and mirror
    /// (R^t·H = H·R^-t). Changing them here re-develops nothing until 完成.
    @State private var spin: Double
    @State private var flip: Bool
    /// A quarter turn animates as one rigid piece: the new layout is put in place at once, counter-turned and
    /// scaled to look like the old, and only this rotation and scale ease back to nothing.
    @State private var turnLag: Double = 0
    @State private var turnScale: CGFloat = 1
    @State private var stageArea: CGSize = .zero
    /// The picture with the keystone drawn in (the crop's turn and straighten are the stage's own); nil = none.
    @State private var keystoned: UIImage?
    /// The picture at most 1000 px, made once for those redraws.
    @State private var small: CGImage?
    /// 自动 running, and what it said when it found nothing.
    @State private var autoBusy = false
    @State private var autoNote: String?

    init(image: UIImage, onDone: @escaping (FrameCrop) -> Void, onCancel: @escaping () -> Void, crop: FrameCrop) {
        self.image = image; self.onDone = onDone; self.onCancel = onCancel
        _crop = State(initialValue: crop)
        let m = crop.mirrored == true
        _spin = State(initialValue: Double((m ? -crop.quarterTurns : crop.quarterTurns) * 90))
        _flip = State(initialValue: m)
        // The whole picture, only straightened: turned back, it is whole again.
        var whole = crop
        (whole.cx, whole.cy, whole.width, whole.height) = (0.5, 0.5, 1, 1)
        let fit = whole.fitted(in: CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale))
        if max(abs(fit.width - crop.width), abs(fit.height - crop.height), abs(fit.cx - crop.cx), abs(fit.cy - crop.cy)) < 0.002 {
            _composed = State(initialValue: whole)
        }
    }

    /// The box as it was made by hand, before 拉直 and the perspective shrank it to stay on the picture: it grows back as
    /// they are turned back. Nil: the crop itself.
    @State private var composed: FrameCrop?

    private func reshape(_ change: (inout FrameCrop) -> Void) {
        var whole = composed ?? crop
        change(&whole)
        composed = whole
        crop = whole.fitted(in: source)
    }

    /// A quarter turn on screen: the stage's sides swap.
    private var sideways: Bool { Int((spin / 90).rounded()) % 2 != 0 }
    /// The crop when a drag began, which part of the box the finger holds, and how far it had come by then (after a pinch).
    @State private var dragStart: (crop: FrameCrop, part: Part, from: CGSize)?

    /// The box's sides the finger holds, −1 the left or top one, 1 the right or bottom: both a corner, neither the picture.
    private typealias Part = (x: Int, y: Int)

    private var source: CGSize { CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale) }

    var body: some View {
        content
            .overlay(alignment: .top) {
                if let autoNote {
                    Text(autoNote)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14).frame(height: 34)
                        .labGlassNote(in: Capsule())
                        .padding(.top, 64)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            // The keystoned picture, redrawn (small, off the main thread) as the sliders move.
            .task(id: "\(crop.keystoneV ?? 0)|\(crop.keystoneH ?? 0)") {
                var warp = FrameCrop(); warp.keystoneV = crop.keystoneV; warp.keystoneH = crop.keystoneH
                guard warp.hasKeystone else { keystoned = nil; return }
                // A moving slider: only the value it rests on for a moment is drawn.
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                if small == nil { small = image.cgImage.flatMap { Self.shrunk($0, to: 1000) } }
                guard let small else { return }
                let made = await Task.detached(priority: .userInitiated) {
                    warp.keystoned(small, space: CGColorSpace(name: CGColorSpace.displayP3)!)
                }.value
                if !Task.isCancelled, let made { keystoned = UIImage(cgImage: made) }
            }
    }

    /// `image` no longer than `edge` pixels.
    nonisolated private static func shrunk(_ image: CGImage, to edge: Int) -> CGImage? {
        let long = max(image.width, image.height)
        guard long > edge else { return image }
        let k = Double(edge) / Double(long)
        let w = max(1, Int(Double(image.width) * k)), h = max(1, Int(Double(image.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    @Environment(\.labWindowSize) private var windowSize

    private var stageView: some View {
        GeometryReader { proxy in
            let area = proxy.size
            let inner = sideways ? CGSize(width: area.height, height: area.width) : area
            stage(in: inner)
                .rotationEffect(.degrees(spin + turnLag))
                .scaleEffect(x: (flip ? -1 : 1) * turnScale, y: turnScale)
                .frame(width: area.width, height: area.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if g.translation == .zero { dragStart = nil; frozen = nil }      // a new finger, whatever became of the last
                        if pinchStart == nil {
                            drag(start: toStage(g.startLocation, area: area, inner: inner),
                                 translation: toStage(g.translation), inner: inner)
                        }
                    }
                    .onEnded { _ in settle() })
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { g in pinch(g.magnification) }
                    .onEnded { _ in pinchStart = nil; settle() })
    }
    .clipped()
    .onGeometryChange(for: CGSize.self, of: { $0.size }) { stageArea = $0 }
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack {
                Button(String(localized: "取消"), action: onCancel)
                Spacer()
                Text(String(localized: "裁剪")).font(.headline)
                Spacer()
                Button(String(localized: "完成")) { onDone(crop.snapped(in: source)) }.fontWeight(.semibold)
            }
            .foregroundStyle(Color.labCream)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            if LabLayout.toolsBeside(windowSize) {
                // A wide window on its side: the picture as large as it goes, the controls in a column beside it.
                HStack(spacing: 0) {
                    stageView
                    ScrollView { controls.padding(.top, 8) }
                        .frame(width: 360)
                }
            } else {
                stageView
                controls
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    // MARK: the picture and the box
    //
    // As in Photos: the box sits still, filling the stage; drag moves the picture under it, pinch zooms it.
    // The corners and sides reshape the box; it grows back to fill the stage when the finger lifts.

    /// Source (view) pixel → stage point: `origin + p * s`. Held still while a finger is down.
    private struct Mapping { var s: CGFloat; var origin: CGPoint }
    @State private var frozen: Mapping?
    @State private var pinchStart: FrameCrop?

    private func fittedMapping(_ c: FrameCrop, in area: CGSize) -> Mapping {
        let box = c.rect(in: source)
        let inset: CGFloat = 24
        let s = min((area.width - 2 * inset) / box.width, (area.height - 2 * inset) / box.height)
        let view = CGSize(width: box.width * s, height: box.height * s)
        return Mapping(s: s, origin: CGPoint(x: (area.width - view.width) / 2 - box.minX * s,
                                             y: (area.height - view.height) / 2 - box.minY * s))
    }

    private func stage(in area: CGSize) -> some View {
        let m = frozen ?? fittedMapping(crop, in: area)
        let box = crop.rect(in: source)
        let viewBox = CGRect(x: m.origin.x + box.minX * m.s, y: m.origin.y + box.minY * m.s,
                             width: box.width * m.s, height: box.height * m.s)
        return ZStack(alignment: .topLeading) {
            Image(uiImage: keystoned ?? image)
                .resizable()
                .frame(width: source.width * m.s, height: source.height * m.s)
                .rotationEffect(.degrees(crop.angle))
                .position(x: m.origin.x + source.width / 2 * m.s, y: m.origin.y + source.height / 2 * m.s)
            // Dim everything outside the box.
            Path { p in
                p.addRect(CGRect(origin: .zero, size: area).insetBy(dx: -area.width, dy: -area.height))
                p.addRect(viewBox)
            }
            .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)
            grid(viewBox)
        }
        .frame(width: area.width, height: area.height)
        .allowsHitTesting(false)
    }

    /// A screen vector into the unturned stage: undo the mirror, then the turn.
    private func toStage(_ v: CGSize) -> CGSize {
        let x = flip ? -v.width : v.width, y = v.height
        let a = -spin * .pi / 180, c = cos(a), s = sin(a)
        return CGSize(width: x * c - y * s, height: x * s + y * c)
    }

    private func toStage(_ p: CGPoint, area: CGSize, inner: CGSize) -> CGPoint {
        let v = toStage(CGSize(width: p.x - area.width / 2, height: p.y - area.height / 2))
        return CGPoint(x: inner.width / 2 + v.width, y: inner.height / 2 + v.height)
    }

    private func turnLeft() {
        let d: Double = flip ? 90 : -90
        let area = stageArea
        func boxScale(sideways: Bool) -> CGFloat {
            let inner = sideways ? CGSize(width: area.height, height: area.width) : area
            return fittedMapping(crop, in: inner).s
        }
        let before = boxScale(sideways: sideways), after = boxScale(sideways: !sideways)
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) {
            spin += d
            crop = crop.turned(-1)
            composed = composed?.turned(-1)
            turnLag = -d
            turnScale = after > 0 ? before / after : 1
        }
        // The next update, so the counter-turn is drawn first and the ease starts from it.
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.3)) { turnLag = 0; turnScale = 1 }
        }
    }

    private func mirror() {
        withAnimation(.easeInOut(duration: 0.3)) {
            flip.toggle()
            crop = crop.flipped(vertically: false)
            composed = composed?.flipped(vertically: false)
        }
    }

    private func settle() {
        dragStart = nil
        withAnimation(.easeOut(duration: 0.25)) { frozen = nil }
    }

    private func pinch(_ mag: CGFloat) {
        if pinchStart == nil { pinchStart = crop; dragStart = nil; frozen = nil }
        guard let start = pinchStart else { return }
        let floor = FrameCrop.minSide / max(start.width, start.height)
        let k = max(Double(1 / max(mag, 0.01)), floor)
        crop = zoomed(start, by: k)
        composed = nil
    }

    /// `c` with its sides times `k` about its centre; zooming out past the picture's edge pulls the centre in,
    /// then stops at the largest box that fits.
    private func zoomed(_ c: FrameCrop, by k: Double) -> FrameCrop {
        func at(_ k: Double, pull t: Double) -> FrameCrop {
            var g = c
            g.width = c.width * k; g.height = c.height * k
            g.cx = c.cx + (0.5 - c.cx) * t; g.cy = c.cy + (0.5 - c.cy) * t
            return g
        }
        if at(k, pull: 0).fits(in: source) { return at(k, pull: 0) }
        if at(k, pull: 1).fits(in: source) {
            var lo = 0.0, hi = 1.0
            for _ in 0..<20 { let mid = (lo + hi) / 2; if at(k, pull: mid).fits(in: source) { hi = mid } else { lo = mid } }
            return at(k, pull: hi)
        }
        var lo = 1.0, hi = k                               // only zooming out gets here
        for _ in 0..<20 { let mid = (lo + hi) / 2; if at(mid, pull: 1).fits(in: source) { lo = mid } else { hi = mid } }
        return at(lo, pull: 1).fits(in: source) ? at(lo, pull: 1) : c
    }

    private func grid(_ r: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            Path { p in
                for i in 1...2 {
                    let x = r.minX + r.width * CGFloat(i) / 3, y = r.minY + r.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                    p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
                }
            }
            .stroke(Color.white.opacity(dragStart == nil ? 0.25 : 0.5), lineWidth: 0.5)
            Path { $0.addRect(r) }.stroke(Color.white, lineWidth: 1.5)
            Path { p in
                let l: CGFloat = 18
                for (c, sx, sy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1.0, 1.0),
                                    (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0), (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0)] {
                    p.move(to: CGPoint(x: c.x + l * sx, y: c.y)); p.addLine(to: c); p.addLine(to: CGPoint(x: c.x, y: c.y + l * sy))
                }
                for x in [r.minX, r.maxX] { p.move(to: CGPoint(x: x, y: r.midY - l / 2)); p.addLine(to: CGPoint(x: x, y: r.midY + l / 2)) }
                for y in [r.minY, r.maxY] { p.move(to: CGPoint(x: r.midX - l / 2, y: y)); p.addLine(to: CGPoint(x: r.midX + l / 2, y: y)) }
            }
            .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .square))
        }
        .allowsHitTesting(false)
    }

    private func drag(start p: CGPoint, translation: CGSize, inner: CGSize) {
        let mapping = frozen ?? fittedMapping(crop, in: inner)
        let k = mapping.s
        if dragStart == nil {
            let r = crop.rect(in: source)
            let box = CGRect(x: mapping.origin.x + r.minX * k, y: mapping.origin.y + r.minY * k,
                             width: r.width * k, height: r.height * k)
            /// The side `reach` from the finger, the nearer of the two.
            func side(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat, reach: CGFloat) -> Int {
                min(abs(v - lo), abs(v - hi)) >= reach ? 0 : abs(v - lo) <= abs(v - hi) ? -1 : 1
            }
            var part: Part = (side(p.x, box.minX, box.maxX, reach: 30), side(p.y, box.minY, box.maxY, reach: 30))
            if part.x == 0 || part.y == 0 {                 // one side alone: a finger closer to it, or it is the picture's
                part = (side(p.x, box.minX, box.maxX, reach: 20), side(p.y, box.minY, box.maxY, reach: 20))
            }
            // Left over from a pinch: it goes on moving the picture, from where it is.
            if !box.insetBy(dx: -30, dy: -30).contains(p) || translation != .zero { part = (0, 0) }
            dragStart = (crop, part, translation)
            if part != (0, 0) { frozen = mapping }          // reshaping: the picture holds still, the box moves
        }
        guard let start = dragStart else { return }
        let d = CGSize(width: (translation.width - start.from.width) / k, height: (translation.height - start.from.height) / k)
        let r0 = start.crop.rect(in: source), held = start.part, ratio = start.crop.ratio(source: source)
        let minSide = FrameCrop.minSide * min(source.width, source.height)
        /// The crop with the finger that far from where it came down.
        func at(_ dx: CGFloat, _ dy: CGFloat) -> FrameCrop {
            var r = r0
            if held == (0, 0) {
                r = r.offsetBy(dx: -dx, dy: -dy)                 // the picture follows the finger
            } else {
                // The opposite corner stays put, or the middle of the opposite side.
                var w = held.x == 0 ? r.width : max(minSide, r.width + dx * CGFloat(held.x))
                var h = held.y == 0 ? r.height : max(minSide, r.height + dy * CGFloat(held.y))
                if let ratio {
                    // Follow whichever side the finger moved more; the other keeps the ratio.
                    if held.y == 0 || held.x != 0 && abs(d.width) >= abs(d.height) * ratio { h = w / ratio } else { w = h * ratio }
                }
                r = CGRect(x: held.x == 0 ? r.midX - w / 2 : held.x < 0 ? r.maxX - w : r.minX,
                           y: held.y == 0 ? r.midY - h / 2 : held.y < 0 ? r.maxY - h : r.minY, width: w, height: h)
            }
            var c = start.crop
            c.setRect(r, in: source)
            return c
        }
        // Stop at the picture's edge and slide along it: the most of each axis's way that still fits, of both at once where
        // the box keeps a shape. (Keeping only the last place that fitted left a quick drag short of the edge.)
        func most(_ crop: (CGFloat) -> FrameCrop) -> CGFloat {
            if crop(1).fits(in: source) { return 1 }
            var lo: CGFloat = 0, hi: CGFloat = 1
            for _ in 0..<16 { let mid = (lo + hi) / 2; if crop(mid).fits(in: source) { lo = mid } else { hi = mid } }
            return lo
        }
        if held != (0, 0), ratio != nil {
            let t = most { at($0 * d.width, $0 * d.height) }
            crop = at(t * d.width, t * d.height)
        } else {
            let tx = most { at($0 * d.width, 0) }, ty = most { at(tx * d.width, $0 * d.height) }
            crop = at(tx * d.width, ty * d.height)
        }
        if crop != start.crop { composed = nil }
    }

    // MARK: controls

    private var controls: some View {
        VStack(spacing: 14) {
            HStack {
                Text(String(localized: "拉直")).font(.footnote)
                Spacer()
                Text(String(format: "%.1f°", shownAngle))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(crop.angle == 0 ? Color.labDim : Color.labCream)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { setAngle(0) }
            .accessibilityHidden(true)      // the slider says both
            LabSlider(value: Binding(get: { shownAngle }, set: { setAngle((($0 * 10).rounded() / 10) * (flip ? -1 : 1)) }),
                      range: -FrameCrop.maxAngle...FrameCrop.maxAngle)
                .tint(Color.labRed)
                .accessibilityLabel(String(localized: "拉直"))
                .accessibilityValue(String(format: "%.1f°", shownAngle))

            // Perspective: a building's converging verticals (垂直) or a wall seen from the side (水平) made square.
            // As seen: the stored keystones are in the photograph's own axes, the sliders in the screen's.
            let seen = shownKeystone
            keystoneRow(String(localized: "垂直透视"), value: seen.v) { setShownKeystone(h: seen.h, v: $0) }
            keystoneRow(String(localized: "水平透视"), value: seen.h) { setShownKeystone(h: $0, v: seen.v) }

            chipRow {
                chip(autoBusy ? String(localized: "正在找线…") : String(localized: "自动"), symbol: "wand.and.stars", on: false, action: autoUpright)
                    .disabled(autoBusy)
                chip("", symbol: "rotate.left", on: false, action: turnLeft)
                    .accessibilityLabel(String(localized: "向左转 90°"))
                chip("", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", on: false, action: mirror)
                    .accessibilityLabel(String(localized: "水平翻转"))
                ForEach(FrameCrop.Aspect.allCases) { a in
                    chip(a.title, on: crop.aspect == a) { setAspect(a, portrait: standsUpright(a)) }
                }
                // 横 / 竖 as seen: a quarter turn swaps them.
                chip(crop.portrait != sideways ? String(localized: "竖") : String(localized: "横"), symbol: "rectangle.portrait.rotate", on: false) {
                    setAspect(crop.aspect, portrait: !crop.portrait)
                }
                .disabled(crop.aspect == .free || crop.aspect == .square)
                .opacity(crop.aspect == .free || crop.aspect == .square ? 0.4 : 1)
            }

            Button(String(localized: "重置")) {
                withAnimation(.easeInOut(duration: 0.3)) {
                    crop = FrameCrop(); composed = nil
                    spin = (spin / 360).rounded() * 360; flip = false
                }
            }
                .font(.footnote)
                .foregroundStyle(crop.isIdentity ? Color.secondary : Color.labCream)
                .disabled(crop.isIdentity)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }

    /// The chips: one row to scroll under the picture, wrapped in the column beside it.
    @ViewBuilder private func chipRow<C: View>(@ViewBuilder _ chips: () -> C) -> some View {
        if LabLayout.toolsBeside(windowSize) {
            TileFlow(spacing: 6) { chips() }
        } else {
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { chips() } }
        }
    }

    private func chip(_ title: String, symbol: String? = nil, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol) }
                if !title.isEmpty { Text(title) }
            }
            .font(.system(.caption, weight: on ? .semibold : .medium))
            .foregroundStyle(on ? Color.black : Color.labCream)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(on ? Color.labCream : Color.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// One perspective slider; a double tap on its name or number sets it back to 0.
    private func keystoneRow(_ title: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.footnote).lineLimit(1).minimumScaleFactor(0.6).frame(width: 64, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { set(0) }
            LabSlider(value: Binding(get: { value }, set: { set(($0 * 100).rounded() / 100) }), range: -1...1)
                .tint(Color.labRed)
            Text(String(format: "%+.0f", value * 100))
                .font(.caption.monospacedDigit())
                .foregroundStyle(value == 0 ? Color.labDim : Color.labCream)
                .frame(width: 36, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { set(0) }
        }
        .accessibilityElement(children: .combine)
    }

    /// 自动: straighten and perspective from the picture's straight lines (`AutoUpright`), then the box fitted to it.
    private func autoUpright() {
        autoBusy = true
        let turns = crop.quarterTurns
        if small == nil { small = image.cgImage.flatMap { Self.shrunk($0, to: 1000) } }
        guard let picture = small else { autoBusy = false; return }
        Task {
            let fit = await Task.detached(priority: .userInitiated) { AutoUpright.fit(picture, turns: turns) }.value
            autoBusy = false
            guard let fit, fit.angle != 0 || fit.keystoneV != 0 || fit.keystoneH != 0 else {
                withAnimation { autoNote = fit == nil ? String(localized: "没找到可以对齐的直线") : String(localized: "已经是正的了") }
                try? await Task.sleep(for: .seconds(2))
                withAnimation { autoNote = nil }
                return
            }
            withAnimation(.easeOut(duration: 0.2)) {
                reshape {
                    $0.angle = fit.angle
                    $0.keystoneV = fit.keystoneV == 0 ? nil : fit.keystoneV
                    $0.keystoneH = fit.keystoneH == 0 ? nil : fit.keystoneH
                }
            }
        }
    }

    /// Quarter turns clockwise on screen, 0…3.
    private var screenTurns: Int { ((Int((spin / 90).rounded()) % 4) + 4) % 4 }

    /// The keystone vector (h, v) transforms like a point: d = 1 − k·p, so on screen k' = M·k (M = mirror · turn).
    private var shownKeystone: (h: Double, v: Double) {
        var (x, y) = (crop.keystoneH ?? 0, crop.keystoneV ?? 0)
        for _ in 0..<screenTurns { (x, y) = (-y, x) }
        return ((flip ? -x : x) + 0, y + 0)          // + 0: no "-0" on the label
    }

    private func setShownKeystone(h: Double, v: Double) {
        var (x, y) = (flip ? -h : h, v)
        for _ in 0..<screenTurns { (x, y) = (y, -x) }
        setKeystone(v: y, h: x)
    }

    private func setKeystone(v: Double, h: Double) {
        reshape {
            $0.keystoneV = abs(v) < 0.005 ? nil : v
            $0.keystoneH = abs(h) < 0.005 ? nil : h
        }
    }

    private var shownAngle: Double { (flip ? -crop.angle : crop.angle) + 0 }          // + 0: no "-0.0"

    private func setAngle(_ a: Double) { reshape { $0.angle = a } }

    /// Which way up a shape just picked stands: 原始 as the photograph, another as the box does now (a square one: as the
    /// photograph). An upright photo's 原始 was a crop on its side.
    private func standsUpright(_ a: FrameCrop.Aspect) -> Bool {
        let box = crop.rect(in: source)
        return a == .original || abs(box.width - box.height) < 1 ? source.height > source.width : box.height > box.width
    }

    /// The largest box of the new shape round the current centre that fits.
    private func setAspect(_ a: FrameCrop.Aspect, portrait: Bool) {
        var next = crop
        next.aspect = a
        next.portrait = portrait
        guard let ratio = next.ratio(source: source) else {
            crop = next
            composed?.aspect = a
            composed?.portrait = portrait
            return
        }
        let w = min(source.width, source.height * ratio)
        next.setRect(CGRect(x: next.cx * source.width - w / 2, y: next.cy * source.height - w / ratio / 2,
                            width: w, height: w / ratio), in: source)
        composed = next
        crop = next.fitted(in: source)
    }
}
