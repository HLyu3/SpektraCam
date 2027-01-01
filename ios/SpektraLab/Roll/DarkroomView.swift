//  DarkroomView.swift — the darkroom's page: a roll that is out of the film camera is developed, looked at on the light box and
//  printed. On its side like the camera's page (`SidewaysPage`); the bench is `DarkroomStage`'s, the page adds a line of help.

import RealityKit
import SwiftUI

struct DarkroomView: View {
    let model: ViewModel
    let active: Bool
    /// To the wall with what was made, and back to where the roll was.
    let close: () -> Void, back: () -> Void
    @State private var stage: DarkroomStage
    @State private var choosing = false
    @AppStorage(RollSounds.key) private var sound = true
    @AppStorage("SpektraLab.rollHints") private var hints = true
    @Environment(\.scenePhase) private var phase

    init(model: ViewModel, id: FilmRoll.ID, active: Bool, close: @escaping () -> Void, back: @escaping () -> Void) {
        self.model = model; self.active = active; self.close = close; self.back = back
        _stage = State(initialValue: DarkroomStage(id))
    }

    var body: some View {
        SidewaysPage { size, edges, _ in
            ZStack {
                SceneView(world: stage.ready ? stage.world : nil) { [stage] in stage.tick($0) }
                    .task { stage.model = model; await stage.build() }
                .allowsHitTesting(false)
                .opacity(stage.ready ? 1 : 0)
                .animation(.easeOut(duration: 0.6), value: stage.ready)
                if !stage.ready, stage.failed == nil { Image(systemName: "drop").font(.system(.title)).foregroundStyle(Color.labDim).symbolEffect(.pulse).accessibilityLabel(String(localized: "正在打开")) }
                touch
                if hints, stage.ready, !onTable { RollGuide(stage: stage) }
                Group {
                    if onTable, let roll = stage.roll, let stock = stage.stock {
                        FilmTable(stage: stage, roll: roll, stock: stock, size: size, edges: edges).transition(.opacity)
                        if stage.act == .slide, let shot = stage.shot {
                            Color.black.opacity(0.55).onTapGesture(perform: stage.toTable).transition(.opacity)
                            SlideMount(picture: stage.print, number: shot.frame, film: stock.name).frame(height: size.height - 150).offset(y: -8).transition(.scale(scale: 0.7).combined(with: .opacity))
                        }
                    }
                }
                .animation(.easeInOut(duration: 0.45), value: stage.act)
                chrome.padding(edges).padding(EdgeInsets(top: 14, leading: 12, bottom: 14, trailing: 12))
                if let failed = stage.failed { Text(failed).font(.system(.footnote)).foregroundStyle(Color.labCream).padding() }
            }
            .onChange(of: size, initial: true) { stage.size = size }
        }
        .onAppear { stage.wake(); model.capture.inDarkroom = true }
        .onDisappear { stage.sleep(); model.capture.inDarkroom = false }
        .onChange(of: phase) { _, now in if now == .active { stage.wake() } else { stage.save() } }
        // The roll is gone: the last of it printed, here or at 冲印店.
        .onChange(of: stage.ready && stage.roll == nil) { _, gone in if gone { close() } }
    }

    private var onTable: Bool { stage.act == .table || stage.act == .slide }

    private var touch: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if choosing { return }
                    if stage.hand == nil, v.translation == .zero { stage.began(v.startLocation) }
                    stage.moved(v.location)
                }
                .onEnded { _ in if choosing { withAnimation(.snappy) { choosing = false } } else { stage.ended() } })
            .accessibilityElement()
            .accessibilityLabel(String(localized: "暗房"))
            .accessibilityValue(help)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { stage.help() }
    }

    // MARK: the page's buttons

    private var chrome: some View {
        VStack {
            HStack(alignment: .top) {
                switch stage.act {
                case .slide, .expose, .print: RollIcon(symbol: "chevron.left", label: String(localized: "回到底片"), action: stage.toTable).disabled(stage.exposing && stage.act == .expose)
                default: RollIcon(symbol: "xmark", label: String(localized: "关闭"), action: back)
                }
                Spacer()
                if let words = stage.note ?? stage.bubble {
                    Text(words)
                        .font(stage.note == nil ? .system(.title2, design: .monospaced, weight: .semibold) : .system(.footnote, weight: .semibold))
                        .foregroundStyle(stage.rung && stage.note == nil ? Color.labRed : Color.labCream)
                        .contentTransition(.numericText())
                        .padding(.horizontal, 18).frame(height: 44)
                        .labGlassNote(in: Capsule())
                        .transition(.opacity)
                }
                Spacer()
                RollIcon(symbol: hints ? "lightbulb.fill" : "lightbulb.slash", label: hints ? String(localized: "隐藏提示") : String(localized: "显示提示")) { hints.toggle() }
                RollIcon(symbol: sound ? "speaker.wave.2.fill" : "speaker.slash.fill", label: sound ? String(localized: "关闭机械声") : String(localized: "打开机械声")) { sound.toggle() }
            }
            .animation(.snappy(duration: 0.2), value: stage.note)
            Spacer()
            ZStack(alignment: .bottom) {
                if choosing { papers.transition(.move(edge: .bottom).combined(with: .opacity)) } else if stage.ready { foot.transition(.opacity) }
            }
            .animation(.snappy, value: stage.act)
        }
    }

    @ViewBuilder private var foot: some View {
        switch stage.act {
        case .expose where !stage.exposing:
            HStack(alignment: .bottom) {
                paperButton
                Spacer()
                timer
                Spacer()
                RollCorner(title: String(localized: "开始曝光"), symbol: "lightbulb.max", strong: true) { stage.expose() }
            }
        case .print:
            HStack {
                RollCorner(title: String(localized: "换个时间重印"), symbol: "arrow.counterclockwise") { stage.back() }
                Spacer()
                keep
            }
        case .slide: HStack { Spacer(); if stage.print != nil { keep } }
        default:
            RollFoot(hint: hints ? RollHint(text: help, show: show) : nil) {
                if inTank { atLab(String(localized: "交给冲印店")) }
            } right: {
                if stage.act == .table, let roll = stage.roll, !roll.left.isEmpty { atLab(Self.restWord(roll, slide: stage.slide)) }
            }
        }
    }

    private var show: (() -> Void)? { canShow ? { stage.help() } : nil }

    /// What the lab does with a developed roll.
    static func restWord(_ r: FilmRoll, slide: Bool) -> String {
        let n = r.left.count
        return slide ? String(localized: "其余的都收进底片页") : n == r.shots.count ? String(localized: "\(n) 张一起印") : String(localized: "其余 \(n) 张一起印")
    }

    private var inTank: Bool { switch stage.act { case .load, .lid, .pour, .work, .open, .hang: true; default: false } }

    private var canShow: Bool {
        switch stage.act { case .table, .slide, .expose, .bath, .print: false; case .work: stage.due || stage.rung; default: true }
    }

    private var keep: some View {
        RollCorner(title: String(localized: "收进底片页"), symbol: "tray.and.arrow.down", strong: true) { stage.keep(close) }.disabled(stage.keeping)
    }

    /// Everything that is left, done for you.
    private func atLab(_ title: String) -> some View {
        RollCorner(title: title, symbol: "storefront") { let (id, paper) = (stage.id, stage.paper); Task { await model.lab(id, paper: stage.slide ? nil : paper) }; close() }
    }

    // MARK: paper and time

    private var paperChoice: [Stock] {
        guard let film = stage.roll?.film else { return [] }
        let all = model.catalog.papers.filter { model.catalog.canPrint(film: film, on: $0.id) }
        let top = StockCatalog.recommendedPapers(for: film).compactMap { id in all.first { $0.id == id } }
        return top + all.filter { p in !top.contains { $0.id == p.id } }
    }

    private var paperButton: some View {
        Button { withAnimation(.snappy) { choosing = true } } label: {
            HStack(spacing: 10) {
                if let s = model.catalog.stock(stage.paper) { StockArtwork(stock: s).frame(width: 26, height: 32) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.catalog.stock(stage.paper)?.name ?? stage.paper).font(.system(.footnote, weight: .semibold))
                    Text(String(localized: "换相纸")).font(.system(.caption2)).foregroundStyle(Color.labDim)
                }
                .foregroundStyle(Color.labCream)
            }
            .padding(.leading, 12).padding(.trailing, 16).frame(minHeight: 48)
            .labGlassInteractive(in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var papers: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(paperChoice) { p in
                    let on = p.id == stage.paper
                    Button { stage.paper = p.id; withAnimation(.snappy) { choosing = false } } label: {
                        VStack(spacing: 5) {
                            StockArtwork(stock: p).frame(width: 52, height: 58)
                            Text(p.name).font(.system(.caption2)).foregroundStyle(on ? Color.labRed : Color.labCream).lineLimit(3).multilineTextAlignment(.center).frame(width: 92, height: 42, alignment: .top)
                        }
                        .padding(7).contentShape(Rectangle())
                        .background(Color.white.opacity(on ? 0.16 : 0.05), in: RoundedRectangle(cornerRadius: 10))
                        .overlay { if on { RoundedRectangle(cornerRadius: 10).stroke(Color.labRed, lineWidth: 1.5) } }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(2)
        }
        .padding(14)
        .frame(maxWidth: 720)
        .labGlassNote(in: RoundedRectangle(cornerRadius: 22))
    }

    /// The enlarger's clock: longer, darker.
    private var timer: some View {
        HStack(spacing: 4) {
            step("minus", String(localized: "短一点，更亮"), -1)
            VStack(spacing: 1) {
                Text(String(localized: "\(FilmRoll.seconds(at: stage.mark).formatted(.number.precision(.fractionLength(0...1)))) 秒")).font(.system(.title3, design: .monospaced, weight: .semibold)).contentTransition(.numericText())
                Text(stage.mark == 0 ? String(localized: "标准时间") : stage.mark > 0 ? String(localized: "会印得深一点") : String(localized: "会印得亮一点")).font(.system(.caption2)).foregroundStyle(Color.labDim)
            }
            .foregroundStyle(Color.labCream)
            .frame(minWidth: 118)
            step("plus", String(localized: "长一点，更深"), 1)
        }
        .padding(4)
        .labGlassNote(in: Capsule())
        .animation(.snappy(duration: 0.2), value: stage.mark)
    }

    private func step(_ symbol: String, _ label: String, _ by: Int) -> some View {
        Button { stage.mark += by; stage.sounds.play(.detent); stage.tap(.rigid, 0.5) } label: {
            Image(systemName: symbol).font(.system(.callout, weight: .semibold)).foregroundStyle(Color.labCream).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!FilmRoll.marks.contains(stage.mark + by))
        .accessibilityLabel(label)
    }

    // MARK: help

    private var trays: [String] { stage.process == .silver ? [String(localized: "显影"), String(localized: "停显"), String(localized: "定影")] : [String(localized: "彩显"), String(localized: "漂定"), String(localized: "水洗")] }

    private var help: String {
        switch stage.act {
        case .load: String(localized: "关灯了，全凭手感：左右来回拧，把胶片卷进片轴")
        case .lid: String(localized: "卷好了。盖上罐盖，就能开灯")
        case .pour: String(localized: "把 \(stage.tankBath + 1) 号瓶倒进罐里")
        case .work:
            if stage.rung { String(localized: "时间到了！拿到水槽上倒掉") }
            else if stage.due { String(localized: "把罐子翻过来再放正，药水才均匀。摇一下手机也行") }
            else { String(localized: "药水在起作用，等一会儿") }
        case .open: String(localized: "洗好了。拧开罐盖，看看底片")
        case .hang: String(localized: "捏住胶片往上拉")
        case .table: stage.negatives.isEmpty ? String(localized: "正在把底片放上灯箱") : stage.slide ? String(localized: "点一格，装进片夹") : String(localized: "点一格，印成照片")
        case .slide: ""
        case .expose: stage.exposing ? String(localized: "正在曝光") : String(localized: "选好相纸和时间，点“开始曝光”")
        case .carry(let k): String(localized: "把相纸放进第 \(k + 1) 盘：\(trays[k])")
        case .bath(0): String(localized: "画面慢慢出来了，轻轻晃一晃盘子")
        case .bath(let k): trays[k] + "…"
        case .print: String(localized: "印好了")
        }
    }
}
