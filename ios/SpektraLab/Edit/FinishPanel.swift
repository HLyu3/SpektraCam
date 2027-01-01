//  FinishPanel.swift — the 后期 deck: Layer 2's light, colour, HSL, curve and
//  colour balance. Upstream's panels lean on the Mac design system, so this is
//  written for the phone; the model (`Adjustments`) is upstream's.

import SwiftUI

struct FinishPanel: View {
    var model: ViewModel
    /// Set by the editor's deck, which shows its own tool row: one tool, no header of its own.
    var fixedTool: FinishTool? = nil
    @State private var chosenTool: FinishTool = .light
    private var tool: FinishTool { fixedTool ?? chosenTool }
    @State private var hue: HSLHue = .red
    @State private var channel: CurveChannel = .rgb
    @State private var zone: ColorBalance.Zone = .master
    /// 色彩平衡: the chosen wheel large, its hue, strength and brightness as sliders beside it.
    @State private var large = false
    @Environment(\.labDeckSidebar) private var tall
    @State private var output: ChannelMixer.Channel = .red

    enum FinishTool: String, CaseIterable, Identifiable {
        case light = "光线", colour = "色彩", hsl = "HSL", curve = "曲线", balance = "色彩平衡", mixer = "通道混合"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 6) {
            if fixedTool == nil { header }
            switch tool {
            case .light:
                sliders([.exposure, .contrast, .brightness, .highlights, .shadows, .whites, .blacks,
                         .vignette, .vignetteMidpoint])
            case .colour:
                sliders([.temperature, .tint, .saturation, .vibrance])
            case .hsl:
                hslPanel
            case .curve:
                curvePanel
            case .balance:
                balancePanel
            case .mixer:
                mixerPanel
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(FinishTool.allCases) { t in
                        Button { chosenTool = t } label: {
                            HStack(spacing: 3) {
                                Text(tr(t.rawValue))
                                if !isNeutral(t) { Circle().fill(Color.labRed).frame(width: 4, height: 4) }
                            }
                            .font(.system(.caption2, weight: tool == t ? .semibold : .medium))
                            .foregroundStyle(tool == t ? Color.labCream : Color.labDim)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(tool == t ? Color.white.opacity(0.1) : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(tool == t ? .isSelected : [])
                    }
                }
            }
            Button { reset(tool) } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(.caption, weight: .semibold))
                    .frame(width: 30, height: 26)
            }
            .buttonStyle(.plain)
            .foregroundStyle(isNeutral(tool) ? Color.secondary.opacity(0.4) : Color.labCream)
            .disabled(isNeutral(tool))
            .accessibilityLabel(String(localized: "重置\(tr(tool.rawValue))"))
        }
    }

    private func isNeutral(_ t: FinishTool) -> Bool {
        let a = model.adjustments
        switch t {
        case .light: return a.isNeutral(.light)
        case .colour: return a.temperature == 0 && a.tint == 0 && a.saturation == 0 && a.vibrance == 0
        case .hsl: return a.hsl.isNeutral
        case .curve: return a.curves.isIdentity
        case .balance: return a.colorBalance.isNeutral
        case .mixer: return a.channelMixer.isNeutral
        }
    }

    private func reset(_ t: FinishTool) {
        var a = model.adjustments
        switch t {
        case .light: a.reset(.light)
        case .colour: a.temperature = 0; a.tint = 0; a.saturation = 0; a.vibrance = 0
        case .hsl: a.hsl = HSLSet()
        case .curve: a.curves = CurveSet()
        case .balance: a.colorBalance = ColorBalance()
        case .mixer: a.channelMixer = ChannelMixer()
        }
        model.setAdjustments(a)
    }

    private func bind<T>(_ path: WritableKeyPath<Adjustments, T>) -> Binding<T> {
        Binding(get: { model.adjustments[keyPath: path] },
                set: { var a = model.adjustments; a[keyPath: path] = $0; model.setAdjustments(a) })
    }

    // MARK: tools

    private func sliders(_ controls: [Layer2Control]) -> some View {
        ScrollView {
            // Lazy: a slider takes a few ms to make, and half of these are out of sight as the panel comes up.
            LazyVStack(spacing: 7) {
                ForEach(controls) { c in
                    FinishSlider(title: c.title, value: bind(\.[c]), range: c.range, rest: c.rest,
                                 text: c.text)
                }
            }
        }
    }

    private var hslPanel: some View {
        VStack(spacing: 7) {
            HStack(spacing: 0) {
                ForEach(HSLHue.allCases) { h in
                    Button { hue = h } label: {
                        Circle()
                            .fill(Color(hue: h.centre / 360, saturation: 0.75, brightness: 0.9))
                            .frame(width: 20, height: 20)
                            .overlay { Circle().stroke(Color.labCream, lineWidth: hue == h ? 2 : 0).padding(-3) }
                            .overlay(alignment: .topTrailing) {
                                if !model.adjustments.hsl[h].isNeutral {
                                    Circle().fill(Color.labCream).frame(width: 4, height: 4).offset(x: 3, y: -3)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(h.title)
                    .accessibilityAddTraits(hue == h ? .isSelected : [])
                }
            }
            FinishSlider(title: String(localized: "\(hue.title) · 色相"), value: bind(\.hsl[hue].hue), range: HSLSet.range)
            FinishSlider(title: String(localized: "\(hue.title) · 饱和度"), value: bind(\.hsl[hue].saturation), range: HSLSet.range)
            FinishSlider(title: String(localized: "\(hue.title) · 明度"), value: bind(\.hsl[hue].luminance), range: HSLSet.range)
            Spacer(minLength: 0)
        }
    }

    private var curvePanel: some View {
        HStack(spacing: 10) {
            VStack(spacing: 4) {
                ForEach(CurveChannel.allCases) { c in
                    Button { channel = c } label: {
                        Text(c.tab)
                            .font(.system(.caption2, weight: channel == c ? .semibold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(channel == c ? Color.labCream : Color.labDim)
                            .frame(width: 44, height: 26)
                            .background(channel == c ? Color.white.opacity(0.1) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(channel == c ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            CurveEditor(curve: bind(\.curves[channel]), tint: channel.tint)
                .aspectRatio(1, contentMode: .fit)
            Spacer(minLength: 0)
        }
    }

    /// Each output channel takes a share of every input: red out = red in + these offsets.
    private var mixerPanel: some View {
        let tint: [ChannelMixer.Channel: Color] = [.red: .red, .green: .green, .blue: .blue]
        // Scrolls: taller than the deck's panel, it was centred and ran up under the tool row.
        return ScrollView { VStack(spacing: 7) {
            Picker(String(localized: "输出"), selection: $output) {
                ForEach(ChannelMixer.Channel.allCases) { Text(String(localized: "输出\($0.title)")).tag($0) }
            }
            .pickerStyle(.segmented)
            ForEach(ChannelMixer.Channel.allCases) { input in
                FinishSlider(title: String(localized: "取") + input.title, value: bind(\.channelMixer[output][input]),
                             range: ChannelMixer.range, rest: 0,
                             track: LinearGradient(colors: [.black, tint[input] ?? .white],
                                                   startPoint: .leading, endPoint: .trailing))
            }
            // Not a black-and-white tool here: it runs on the finished print, already grey on a silver paper.
            Text(String(localized: "例：输出红里多取一些绿，绿色的地方会偏红。在成片上调，黑白相纸的成片已经是灰的，调它没有作用。双击名字回到 0。"))
                .font(.caption2).foregroundStyle(Color.labDim)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 4) }
    }

    private var balancePanel: some View {
        VStack(spacing: 8) {
            if large {
                HStack(spacing: 2) {
                    ForEach(ColorBalance.Zone.allCases) { z in
                        Button { withAnimation(.labChoice) { zone = z } } label: {
                            Text(z.title).font(.system(.caption, weight: z == zone ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(z == zone ? Color.labCream : Color.labDim)
                                .frame(maxWidth: .infinity, minHeight: 28)
                                .background(Color.white.opacity(z == zone ? 0.1 : 0), in: Capsule())
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(z == zone ? .isSelected : [])
                    }
                    Button { withAnimation(.labRoom) { large = false } } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(.caption, weight: .semibold))
                            .frame(width: 40, height: 28).contentShape(Rectangle().inset(by: -6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "回到四个色轮"))
                }
                .transition(.opacity)
            }
            // All four zones at a glance; the one tapped or dragged gets the 明度 slider. One is the same wheel large and small, so the
            // finger that held it until it grew goes on turning it.
            HStack(alignment: large ? .center : .top, spacing: large ? 16 : 6) {
                ForEach(large ? [zone] : ColorBalance.Zone.allCases) { z in
                    VStack(spacing: 4) {
                        ColourWheel(zone: bind(\.colorBalance[z]), selected: z == zone && !large, pick: { zone = z }) {
                            zone = z
                            if !large { withAnimation(.labRoom) { large = true } }
                        }
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: large ? 240 : tall ? 92 : 70, maxHeight: large ? 240 : tall ? 92 : 70)
                        if !large {
                            Text(z.title).font(.caption2)
                                .foregroundStyle(z == zone ? Color.labCream : Color.labDim)
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(z == zone ? .isSelected : [])
                    .accessibilityAction(named: String(localized: "放大")) { zone = z; large = true }
                    .transition(.opacity)
                }
                if large {
                    VStack(spacing: 4) {
                        FinishSlider(title: String(localized: "色相"), value: bind(\.colorBalance[zone].hue), range: 0...360, text: { String(format: "%.0f°", $0) },
                                     track: LinearGradient(colors: stride(from: 0.0, through: 1, by: 1 / 12).map { Color(hue: $0, saturation: 0.75, brightness: 0.85) },
                                                           startPoint: .leading, endPoint: .trailing))
                        FinishSlider(title: String(localized: "强度"), value: bind(\.colorBalance[zone].saturation), range: 0...1, text: { String(format: "%.0f", $0 * 100) })
                        FinishSlider(title: String(localized: "明度"), value: bind(\.colorBalance[zone].luminance), range: -1...1, text: { Fmt.signed($0 * 100, decimals: 0) })
                    }
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
                }
            }
            if !large {
                FinishSlider(title: String(localized: "\(zone.title) · 明度"), value: bind(\.colorBalance[zone].luminance), range: -1...1, rest: 0,
                             text: { Fmt.signed($0 * 100, decimals: 0) })
                    .transition(.opacity)
                HStack(spacing: 10) {
                    Text(String(localized: "拖动色轮调色相和强度，按住色轮放大细调，双击复位。"))
                        .font(.caption2).foregroundStyle(Color.labDim)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    // The colours change places, each zone's 明度 stays.
                    Button(String(localized: "阴影 ⇄ 高光")) { bind(\.colorBalance).wrappedValue.swapTints() }
                        .buttonStyle(.bordered).tint(Color.labRed).font(.footnote)
                        .lineLimit(1).fixedSize()
                        .disabled(!model.adjustments.colorBalance.canSwapTints)
                        .accessibilityLabel(String(localized: "互换阴影和高光的颜色"))
                }
                .transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        #if DEBUG
        .onTour { if $0 == "balance:large" { withAnimation(.labRoom) { large.toggle() } } }
        #endif
    }
}

// MARK: - a colour wheel (hue round the rim, strength out from the centre)

struct ColourWheel: View {
    @Binding var zone: ColorZone
    let selected: Bool
    let pick: () -> Void
    /// Held still: the wheel is wanted larger.
    let held: () -> Void
    /// Where the puck and the finger were as it began to turn the wheel.
    @State private var start: (puck: CGPoint, finger: CGSize)?
    @State private var grown = 0

    /// The puck in unit coordinates, y up: hue 0° = red on the right, counter-clockwise as on a colour wheel.
    private var puck: CGPoint {
        let h = zone.hue * .pi / 180
        return CGPoint(x: cos(h) * zone.saturation, y: sin(h) * zone.saturation)
    }

    var body: some View {
        GeometryReader { proxy in
            let r = min(proxy.size.width, proxy.size.height) / 2
            let c = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            ZStack {
                // Clockwise from the right on screen is counter-clockwise in hue: the colours run backwards.
                Circle().fill(AngularGradient(colors: stride(from: 1.0, through: 0, by: -1 / 12).map {
                    Color(hue: $0, saturation: 0.75, brightness: 0.85)
                }, center: .center))
                Circle().fill(RadialGradient(colors: [Color(white: 0.55), Color(white: 0.55).opacity(0)],
                                             center: .center, startRadius: 0, endRadius: r))
                Circle().stroke(selected ? Color.labCream : Color.white.opacity(0.2), lineWidth: selected ? 2 : 1)
                Circle()
                    .fill(Color(hue: zone.hue / 360, saturation: zone.saturation * 0.75, brightness: 1))
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .overlay(Circle().inset(by: -1).stroke(Color.black.opacity(0.5), lineWidth: 1))
                    .frame(width: max(12, r * 0.26), height: max(12, r * 0.26))
                    .position(x: c.x + puck.x * r, y: c.y - puck.y * r)
            }
            .contentShape(Circle())
            // The window's points: the wheel grows under the finger.
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { g in
                    // A finger that rests turns nothing.
                    if start == nil {
                        pick()
                        if hypot(g.translation.width, g.translation.height) > 4 { start = (puck, g.translation) }
                    }
                    guard let s = start else { return }
                    // Half speed: a small wheel under a thumb needs it.
                    var x = s.puck.x + (g.translation.width - s.finger.width) / r * 0.5, y = s.puck.y - (g.translation.height - s.finger.height) / r * 0.5
                    let len = hypot(x, y)
                    if len > 1 { x /= len; y /= len }
                    var next = zone
                    next.saturation = min(hypot(x, y), 1)
                    if next.saturation > 0.001 {
                        let deg = atan2(y, x) * 180 / .pi
                        next.hue = deg < 0 ? deg + 360 : deg
                    } else { next.saturation = 0 }
                    zone = next
                }
                .onEnded { _ in start = nil })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.35, maximumDistance: 6).onEnded { _ in grown += 1; held() })
            .sensoryFeedback(.impact(weight: .light), trigger: grown)
            .simultaneousGesture(TapGesture(count: 2).onEnded { var next = zone; next.hue = 0; next.saturation = 0; zone = next })
        }
        .accessibilityElement()
        .accessibilityLabel(String(localized: "色轮"))
        .accessibilityValue(String(format: String(localized: "色相 %.0f°，强度 %.0f"), zone.hue, zone.saturation * 100))
    }
}

// MARK: - a slider (double-tap the title to reset)

struct FinishSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var rest: Double = 0
    var text: (Double) -> String = { Fmt.signed($0, decimals: 0) }
    var track: LinearGradient?

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(.footnote)
                Spacer()
                Text(text(value))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(value == rest ? Color.labDim : Color.labCream)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { value = rest }
            LabSlider(value: $value, range: range)
                .tint(track != nil && range.lowerBound >= 0 ? Color.clear : Color.labRed)      // a whole circle of hues: no fill over it
                .background(alignment: .center) {
                    if let track { Capsule().fill(track).frame(height: 3).opacity(0.7) }
                }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - the curve

struct CurveEditor: View {
    @Binding var curve: Curve
    let tint: Color
    @State private var held: (index: Int, offset: CGPoint)?
    @State private var dropped = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            Canvas { ctx, size in
                let rect = CGRect(origin: .zero, size: size)
                ctx.fill(Path(rect), with: .color(.white.opacity(0.04)))
                var grid = Path()
                for i in 1..<4 {
                    let t = CGFloat(i) / 4
                    grid.move(to: CGPoint(x: t * size.width, y: 0)); grid.addLine(to: CGPoint(x: t * size.width, y: size.height))
                    grid.move(to: CGPoint(x: 0, y: t * size.height)); grid.addLine(to: CGPoint(x: size.width, y: t * size.height))
                }
                ctx.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 0.5)
                var diagonal = Path()
                diagonal.move(to: CGPoint(x: 0, y: size.height)); diagonal.addLine(to: CGPoint(x: size.width, y: 0))
                ctx.stroke(diagonal, with: .color(.white.opacity(0.12)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                var line = Path()
                for i in 0...96 {
                    let x = CGFloat(i) / 96
                    let p = CGPoint(x: x * size.width, y: (1 - curve.evaluate(x)) * size.height)
                    i == 0 ? line.move(to: p) : line.addLine(to: p)
                }
                ctx.stroke(line, with: .color(tint), lineWidth: 1.5)
                for p in curve.points {
                    let c = CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(.white))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let u = CGPoint(x: g.location.x / max(size.width, 1), y: 1 - g.location.y / max(size.height, 1))
                        guard !dropped else { return }
                        var c = curve
                        if held == nil {
                            let t = c.touch(at: u, in: size)
                            held = (t.index, t.offset)
                        }
                        guard let h = held else { return }
                        if let i = c.drag(h.index, to: CGPoint(x: u.x + h.offset.x, y: u.y + h.offset.y)) {
                            held = (i, h.offset)
                        } else {
                            held = nil; dropped = true  // dragged off the plot: the point is gone
                        }
                        curve = c
                    }
                    .onEnded { _ in held = nil; dropped = false }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { curve = .identity })
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel(String(localized: "曲线，双击重置"))
    }
}

extension CurveChannel {
    var tint: Color {
        switch self {
        case .rgb, .luma: Color.labCream
        case .red: .red
        case .green: .green
        case .blue: Color(red: 0.35, green: 0.55, blue: 1)
        }
    }
}
