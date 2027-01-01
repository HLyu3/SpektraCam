//  LocalPanel.swift — the 局部 tool: the panel (layers, the chosen layer's mask parts and their controls, its offsets)
//  and what is drawn and dragged on the picture (handles, the brush, the red 显示范围). The GPU side is LocalAdjust.swift.

import SwiftUI

extension LocalAdjustment.Kind {
    var title: String {
        switch self {
        case .linear: String(localized: "渐变")
        case .radial: String(localized: "径向")
        case .subject: String(localized: "主体")
        case .person: String(localized: "人物")
        case .brush: String(localized: "画笔")
        case .luminance: String(localized: "亮度")
        case .sky: String(localized: "天空")
        }
    }

    var symbol: String {
        switch self {
        case .linear: "square.bottomhalf.filled"
        case .radial: "circle.dashed"
        case .subject: "person.and.background.dotted"
        case .person: "person.fill"
        case .brush: "paintbrush.pointed"
        case .luminance: "sun.max"
        case .sky: "cloud.sun"
        }
    }

    var hint: String {
        switch self {
        case .linear: String(localized: "在照片上拖两个圆点：实心点一端是全部效果，空心点一端没有效果。")
        case .radial: String(localized: "在照片上拖中心移动，拖边上的圆点改大小。")
        case .subject: String(localized: "自动找出照片里的主体（人、动物、物件）。打开「反向」就是只调背景。")
        case .person: String(localized: "自动找出照片里的人，连头发边缘。打开「反向」就是只调人以外的部分。")
        case .brush: String(localized: "用手指在照片上涂出要调的地方，切到「擦」擦掉。双指放大后涂得更细。")
        case .sky: String(localized: "自动找出从照片顶边连过来的亮而不偏暖的区域：蓝天、阴天的白天空。夕阳染红的天、只从树叶缝里露出的天找不全，可以再「相加」一个渐变或画笔补上。")
        case .luminance: String(localized: "选出照片里亮度在这个范围的地方。默认是最亮的部分，常常就是天空；再「交集」一个渐变，就只剩上方的天空。")
        }
    }
}

extension LocalAdjustment.Combine {
    var title: String {
        switch self {
        case .add: String(localized: "相加")
        case .subtract: String(localized: "相减")
        case .intersect: String(localized: "交集")
        }
    }
    var sign: String {
        switch self { case .add: "+"; case .subtract: "−"; case .intersect: "∩" }
    }
}

/// The brush's settings, shared by the panel and the picture; not part of a photo (a stroke keeps its own).
private enum BrushSettings {
    static let size = "SpektraLab.brushSize"            // diameter, % of the picture's long edge
    static let hardness = "SpektraLab.brushHardness"    // 0…100
    static let flow = "SpektraLab.brushFlow"            // 1…100
    static let erase = "SpektraLab.brushErase"
}

// MARK: - the panel

struct LocalPanel: View {
    var model: ViewModel
    @AppStorage(BrushSettings.size) private var brushSize = 6.0
    @AppStorage(BrushSettings.hardness) private var brushHardness = 50.0
    @AppStorage(BrushSettings.flow) private var brushFlow = 100.0
    @AppStorage(BrushSettings.erase) private var brushErase = false

    private var layers: [LocalAdjustment] { model.recipe.localAdjustments ?? [] }
    private var current: LocalAdjustment? { layers.first { $0.id == model.selectedLocal } ?? layers.last }

    var body: some View {
        ToolScroll {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LocalAdjustment.Kind.allCases, id: \.self) { add($0) }
                    }
                }
                if layers.count > 1, let c = current {
                    Picker("", selection: Binding(get: { c.id }, set: { model.selectedLocal = $0; model.selectedLocalPart = 0 })) {
                        ForEach(Array(layers.enumerated()), id: \.element.id) { i, l in
                            Text(String(localized: "局部 \(i + 1)")).tag(l.id)
                        }
                    }
                    .pickerStyle(.menu)
                }
            }
            if let c = current {
                let i = min(model.selectedLocalPart, c.mask.count - 1)
                partsRow(c, selected: i)
                partControls(c, i)
                Picker(String(localized: "作用在"), selection: Binding(get: { c.onFilm }, set: { v in var q = c; q.stage = v ? "film" : nil; update(q) })) {
                    Text(String(localized: "成片（后期）")).tag(false)
                    Text(String(localized: "底片（曝光前）")).tag(true)
                }
                .pickerStyle(.segmented)
                if c.onFilm {
                    Note(String(localized: "像拍摄时遮挡或加光：只用曝光，在胶片曝光前作用到场景上，颗粒、宽容度和高光滚降都由胶片来冲。主体、人物选区在这里不起作用。"))
                }
                ForEach(Array(LocalAdjustment.controls.enumerated()).filter { !c.onFilm || $0.offset == 0 }, id: \.offset) { _, control in
                    let (path, title, range, step) = control
                    FinishSlider(title: title, value: Binding(get: { c[keyPath: path] }, set: { v in
                        var q = c; q[keyPath: path] = (v / step).rounded() * step; update(q)
                    }), range: range, text: { step < 1 ? Fmt.signed($0, decimals: 2) : Fmt.signed($0, decimals: 0) })
                }
                HStack {
                    Button { model.localMaskFlash += 1 } label: { Label(String(localized: "显示范围"), systemImage: "eye") }
                        .buttonStyle(.bordered).tint(Color.labRed)
                    Spacer()
                    Button(role: .destructive) {
                        model.edit { r in r.localAdjustments = (r.localAdjustments ?? []).filter { $0.id != c.id } }
                        model.selectedLocal = nil
                        model.selectedLocalPart = 0
                    } label: { Label(String(localized: "删除这个局部"), systemImage: "trash") }
                }
                .font(.footnote)
            } else {
                Note(String(localized: "加一个渐变、径向、主体、人物、画笔或亮度选区，只调照片的一部分：比如压暗天空、提亮人脸。一个局部的选区还可以再加、减、取交集。最多 4 个局部。"))
            }
        }
    }

    /// The layer's parts as chips (tap to work on one) and the menu that adds one.
    private func partsRow(_ c: LocalAdjustment, selected: Int) -> some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(c.mask.enumerated()), id: \.offset) { i, q in
                        Button { model.selectedLocalPart = i } label: {
                            Text((i == 0 ? "" : q.combine.sign + " ") + q.kind.title)
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 10).frame(height: 28)
                                .foregroundStyle(i == selected ? Color.black : Color.labCream)
                                .background(i == selected ? Color.labCream : Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(i == selected ? .isSelected : [])
                    }
                }
            }
            Menu {
                ForEach(LocalAdjustment.Combine.allCases, id: \.self) { combine in
                    Section(combine.title) {
                        ForEach(LocalAdjustment.Kind.allCases, id: \.self) { kind in
                            Button { addPart(c, kind, combine) } label: { Label(kind.title, systemImage: kind.symbol) }
                        }
                    }
                }
            } label: {
                Label(String(localized: "选区"), systemImage: "plus")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .disabled(c.mask.count >= LocalAdjustment.maxParts)
        }
    }

    /// The chosen part's own controls.
    @ViewBuilder private func partControls(_ c: LocalAdjustment, _ i: Int) -> some View {
        let q = c.mask[i]
        Text(q.kind.hint).font(.caption).foregroundStyle(Color.labDim)
        switch q.kind {
        case .radial:
            FinishSlider(title: String(localized: "羽化"), value: Binding(get: { q.feather * 100 }, set: { v in
                setPart(c, i) { $0.feather = min(max(v.rounded() / 100, 0.02), 1) }
            }), range: 2...100, rest: 50, text: { String(format: "%.0f", $0) })
        case .luminance:
            FinishSlider(title: String(localized: "最暗"), value: Binding(get: { q.lumLow * 100 }, set: { v in
                setPart(c, i) { $0.lumLow = min(v.rounded() / 100, $0.lumHigh) }
            }), range: 0...100, rest: 70, text: { String(format: "%.0f", $0) })
            FinishSlider(title: String(localized: "最亮"), value: Binding(get: { q.lumHigh * 100 }, set: { v in
                setPart(c, i) { $0.lumHigh = max(v.rounded() / 100, $0.lumLow) }
            }), range: 0...100, rest: 100, text: { String(format: "%.0f", $0) })
            FinishSlider(title: String(localized: "过渡"), value: Binding(get: { q.lumSoft * 100 }, set: { v in
                setPart(c, i) { $0.lumSoft = min(max(v.rounded() / 100, 0.01), 0.5) }
            }), range: 1...50, rest: 10, text: { String(format: "%.0f", $0) })
        case .brush:
            Picker("", selection: $brushErase) {
                Text(String(localized: "画")).tag(false)
                Text(String(localized: "擦")).tag(true)
            }
            .pickerStyle(.segmented)
            FinishSlider(title: String(localized: "大小"), value: $brushSize, range: 1...30, rest: 6,
                         text: { String(format: "%.0f", $0) })
            FinishSlider(title: String(localized: "软硬"), value: $brushHardness, range: 0...100, rest: 50,
                         text: { String(format: "%.0f", $0) })
            FinishSlider(title: String(localized: "流量"), value: $brushFlow, range: 1...100, rest: 100,
                         text: { String(format: "%.0f", $0) })
            HStack {
                Button { setPart(c, i) { _ = $0.strokes.popLast() } } label: {
                    Label(String(localized: "撤销一笔"), systemImage: "arrow.uturn.backward")
                }
                .disabled(q.strokes.isEmpty)
                Button(role: .destructive) { setPart(c, i) { $0.strokes = [] } } label: {
                    Label(String(localized: "清空"), systemImage: "xmark")
                }
                .disabled(q.strokes.isEmpty)
            }
            .buttonStyle(.bordered).tint(Color.labRed).font(.footnote)
        default:
            EmptyView()
        }
        HStack {
            Toggle(String(localized: "反向"), isOn: Binding(get: { q.inverted }, set: { v in setPart(c, i) { $0.inverted = v } }))
                .toggleStyle(.button).tint(Color.labRed)
            if i > 0 {
                Picker("", selection: Binding(get: { q.combine }, set: { v in setPart(c, i) { $0.combine = v } })) {
                    ForEach(LocalAdjustment.Combine.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Button(role: .destructive) {
                    var l = c; l.mask.remove(at: i); update(l)
                    model.selectedLocalPart = i - 1
                } label: { Image(systemName: "minus.circle") }
                .accessibilityLabel(String(localized: "删除这部分选区"))
            }
        }
        .font(.footnote)
    }

    private func add(_ kind: LocalAdjustment.Kind) -> some View {
        Button {
            guard layers.count < LocalAdjustment.maxPerPhoto else {
                model.libraryMessage = String(localized: "一张照片最多 \(LocalAdjustment.maxPerPhoto) 个局部调整")
                return
            }
            var l = LocalAdjustment(); l.kind = kind
            model.edit { r in r.localAdjustments = (r.localAdjustments ?? []) + [l] }
            model.selectedLocal = l.id
            model.selectedLocalPart = 0
        } label: {
            Label(kind.title, systemImage: kind.symbol)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12).frame(height: 32)
                .background(Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func addPart(_ c: LocalAdjustment, _ kind: LocalAdjustment.Kind, _ combine: LocalAdjustment.Combine) {
        guard c.mask.count < LocalAdjustment.maxParts else { return }
        var l = c
        l.mask.append(MaskPart(kind: kind, combine: combine))
        update(l)
        model.selectedLocalPart = l.mask.count - 1
    }

    private func setPart(_ c: LocalAdjustment, _ i: Int, _ change: (inout MaskPart) -> Void) {
        var l = c
        var parts = l.mask
        change(&parts[i])
        l.mask = parts
        update(l)
    }

    private func update(_ l: LocalAdjustment) { model.replaceLocal(l) }
}

extension ViewModel {
    /// The layer with `l`'s id replaced by `l`.
    func replaceLocal(_ l: LocalAdjustment) {
        edit { r in
            var list = r.localAdjustments ?? []
            if let i = list.firstIndex(where: { $0.id == l.id }) { list[i] = l }
            r.localAdjustments = list
        }
    }
}

// MARK: - on the picture

/// The chosen part over the picture: handles for a gradient or a radial, a surface to paint on for a brush, and the layer's
/// whole mask in red for a moment after it changes (or 显示范围) — all the time while a brush part is chosen. One finger is
/// the part's, two are the picture's.
struct LocalOverlay: View {
    var model: ViewModel
    let fit: PictureFit
    @AppStorage(BrushSettings.size) private var brushSize = 6.0
    @AppStorage(BrushSettings.hardness) private var brushHardness = 50.0
    @AppStorage(BrushSettings.flow) private var brushFlow = 100.0
    @AppStorage(BrushSettings.erase) private var brushErase = false
    /// The handle a finger has: its number, the part as it was then, and where the finger came down.
    @State private var held: (grip: Int, part: MaskPart, from: CGPoint)?
    @State private var tint: (key: Int, image: CGImage?)?
    @State private var tinted = false
    @State private var tintTask: Task<Void, Never>?
    /// The stroke being painted, in picture fractions.
    @State private var live: [CGPoint] = []

    var body: some View {
        let place = fit.rect, shown = place.size
        let layers = model.recipe.localAdjustments ?? []
        if let l = layers.first(where: { $0.id == model.selectedLocal }) ?? layers.last {
            let i = min(model.selectedLocalPart, l.mask.count - 1), brush = l.mask[i].kind == .brush
            ZStack(alignment: .topLeading) {
                maskTint(l, i, shown)
                switch l.mask[i].kind {
                case .linear: linear(l.mask[i], shown)
                case .radial: radial(l.mask[i], shown)
                case .brush: stroke(shown)
                case .subject, .person, .luminance, .sky: EmptyView()
                }
                ForEach(Array(Self.grips(l.mask[i]).enumerated()), id: \.offset) { _, grip in
                    Circle().fill(grip.filled ? Color.labRed : Color.black.opacity(0.35))
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        .frame(width: 22, height: 22)
                        .position(pt(grip.at.x, grip.at.y, shown))
                }
            }
            .frame(width: shown.width, height: shown.height)
            .position(x: place.midX, y: place.midY)
            .frame(width: fit.view.width, height: fit.view.height)
            .clipped()
            .allowsHitTesting(false)
            .overlay {
                Color.clear.contentShape(Rectangle())
                    .touch(FingerDrag(takes: { brush ? place.contains($0) : grip(at: $0, l.mask[i]) != nil },
                                        began: { p in
                                            if brush { live = [fit.point(p)] } else { held = grip(at: p, l.mask[i]).map { ($0, l.mask[i], p) } }
                                        },
                                        moved: { brush ? paint(to: $0) : drag(to: $0, l, i) },
                                        ended: { kept in
                                            if brush { kept ? commit(l, i) : (live = []) }
                                            else if !kept, let held { replace(l, i, held.part) }       // a second finger: the picture's
                                            held = nil
                                        }))
                    .touch(PictureTouch(on: brush, UITapGestureRecognizer()) { _, at in
                        guard place.contains(at) else { return }
                        live = [fit.point(at)]
                        commit(l, i)
                    })
            }
        }
    }

    // MARK: the mask in red

    @ViewBuilder private func maskTint(_ l: LocalAdjustment, _ i: Int, _ s: CGSize) -> some View {
        let key = maskKey(l)
        // A brush part shows what it has painted the whole time it is chosen (without it a stroke left no trace once
        // lifted); the others show their mask for a moment after a change. Always a view underneath: on an empty
        // Group the task below never ran, so no mask was ever made.
        let painting = l.mask[i].kind == .brush
        ZStack {
            Color.clear
            if tinted || painting || !live.isEmpty, let t = tint, let image = t.image {
                Image(decorative: image, scale: 1).resizable()
                    .opacity(painting && !tinted && live.isEmpty ? 0.75 : 1)
            }
        }
        .frame(width: s.width, height: s.height)
        .allowsHitTesting(false)
        .task(id: key) {
            let image = await model.localMaskImage(l)
            guard !Task.isCancelled else { return }
            let first = tint == nil
            tint = (key, image)
            // A gradient's or radial's own lines say where it is while it is dragged; red would hide the effect.
            let kind = l.mask[i].kind
            if first || (kind != .linear && kind != .radial) { flash() }
        }
        .onChange(of: model.localMaskFlash) { flash() }
        .onChange(of: model.selectedLocalPart) { flash() }
        .onChange(of: l.id) { flash() }
    }

    private func maskKey(_ l: LocalAdjustment) -> Int {
        var h = Hasher(); h.combine(l.mask); h.combine(Int(fit.picture.width)); h.combine(Int(fit.picture.height))
        return h.finalize()
    }

    private func flash() {
        tintTask?.cancel()
        withAnimation(.labChoice) { tinted = true }
        tintTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.6)) { tinted = false }
        }
    }

    // MARK: the brush

    /// The stroke under the finger; its width stays the same on the screen, so zoomed in it paints finer.
    @ViewBuilder private func stroke(_ s: CGSize) -> some View {
        let width = brushSize / 100 * max(s.width, s.height) / fit.zoom
        let points = live.map { pt($0.x, $0.y, s) }
        if let last = points.last {
            Path { path in
                path.addLines(points)
                if points.count == 1 { path.addLine(to: last) }
            }
            .stroke((brushErase ? Color.white : Color.labRed).opacity(0.4),
                    style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            Circle().stroke(Color.white, lineWidth: 1.5)
                .frame(width: width, height: width)
                .position(last)
        }
    }

    /// A point each point and a half on the screen keeps a stroke's JSON small.
    private func paint(to p: CGPoint) {
        let s = fit.rect.size, q = fit.point(p)
        if let last = live.last, hypot((q.x - last.x) * s.width, (q.y - last.y) * s.height) < 1.5 { return }
        live.append(q)
    }

    private func commit(_ l: LocalAdjustment, _ i: Int) {
        defer { live = [] }
        guard !live.isEmpty else { return }
        let r = { (v: CGFloat) in (Double(v) * 10_000).rounded() / 10_000 }
        var part = l.mask[i]
        part.strokes.append(BrushStroke(erase: brushErase, radius: brushSize / 200 / fit.zoom, hardness: brushHardness / 100,
                                        flow: brushFlow / 100, points: live.flatMap { [r($0.x), r($0.y)] }))
        replace(l, i, part)
    }

    private func replace(_ l: LocalAdjustment, _ i: Int, _ part: MaskPart) {
        var layer = l
        layer.mask[i] = part
        model.replaceLocal(layer)
    }

    // MARK: handles

    private typealias Grip = (at: CGPoint, filled: Bool, move: (inout MaskPart, Double, Double) -> Void)

    /// The part's handles, in picture fractions, and what dragging each by so much does.
    private static func grips(_ q: MaskPart) -> [Grip] {
        switch q.kind {
        case .linear:
            return [(CGPoint(x: q.x0, y: q.y0), true, { $0.x0 += $1; $0.y0 += $2 }),
                    (CGPoint(x: q.x1, y: q.y1), false, { $0.x1 += $1; $0.y1 += $2 })]
        case .radial:
            // The size is dragged on the side with room: round a face at the picture's right the handle was off the screen.
            let sx = q.cx > 0.5 ? -1.0 : 1, sy = q.cy > 0.5 ? -1.0 : 1
            return [(CGPoint(x: q.cx, y: q.cy), true, { $0.cx += $1; $0.cy += $2 }),
                    (CGPoint(x: q.cx + sx * q.rx, y: q.cy), false, { q, dx, _ in q.rx = max(q.rx + sx * dx, 0.02) }),
                    (CGPoint(x: q.cx, y: q.cy + sy * q.ry), false, { q, _, dy in q.ry = max(q.ry + sy * dy, 0.02) })]
        default:
            return []
        }
    }

    /// The handle under a finger, the nearest within its reach.
    private func grip(at p: CGPoint, _ q: MaskPart) -> Int? {
        let r = fit.rect
        let far = Self.grips(q).map { hypot(r.minX + $0.at.x * r.width - p.x, r.minY + $0.at.y * r.height - p.y) }
        return far.indices.min { far[$0] < far[$1] }.flatMap { far[$0] <= 25 ? $0 : nil }
    }

    private func drag(to p: CGPoint, _ l: LocalAdjustment, _ i: Int) {
        guard let held, l.mask[i].kind == held.part.kind else { return }
        let s = fit.rect.size
        var part = held.part
        Self.grips(part)[held.grip].move(&part, Double((p.x - held.from.x) / max(s.width, 1)), Double((p.y - held.from.y) / max(s.height, 1)))
        replace(l, i, part)
    }

    private func pt(_ x: Double, _ y: Double, _ s: CGSize) -> CGPoint { CGPoint(x: x * s.width, y: y * s.height) }

    private func linear(_ q: MaskPart, _ s: CGSize) -> some View {
        let a = pt(q.x0, q.y0, s), b = pt(q.x1, q.y1, s)
        return ZStack(alignment: .topLeading) {
            // The two edges of the ramp, square to the line between the handles.
            edgeLine(through: a, along: CGPoint(x: b.x - a.x, y: b.y - a.y), s)
            edgeLine(through: b, along: CGPoint(x: b.x - a.x, y: b.y - a.y), s)
            Path { $0.move(to: a); $0.addLine(to: b) }.stroke(Color.labRed.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
    }

    private func edgeLine(through p: CGPoint, along d: CGPoint, _ s: CGSize) -> some View {
        let len = max(hypot(d.x, d.y), 1), n = CGPoint(x: -d.y / len, y: d.x / len), r = hypot(s.width, s.height)
        return Path { $0.move(to: CGPoint(x: p.x - n.x * r, y: p.y - n.y * r)); $0.addLine(to: CGPoint(x: p.x + n.x * r, y: p.y + n.y * r)) }
            .stroke(Color.white.opacity(0.75), lineWidth: 1)
            .shadow(color: .black.opacity(0.5), radius: 1)
    }

    private func radial(_ q: MaskPart, _ s: CGSize) -> some View {
        let c = pt(q.cx, q.cy, s), rx = q.rx * s.width, ry = q.ry * s.height
        return ZStack(alignment: .topLeading) {
            Ellipse().stroke(Color.white.opacity(0.8), lineWidth: 1.2)
                .frame(width: 2 * rx, height: 2 * ry).position(c)
            Ellipse().stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                .frame(width: 2 * rx * (1 - q.feather), height: 2 * ry * (1 - q.feather)).position(c)
        }
    }
}
