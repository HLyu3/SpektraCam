//  RollView.swift — 一卷: the page the film camera lives on. Always on its side, as one holds a camera: the page itself is
//  turned (the app's window stays upright, as Camera's does), with the phone's Camera Control at the top right, where a
//  shutter button is. What can be done is done on the camera; the page adds one line of help and the film to choose.

import AVFoundation
import AVKit
import RealityKit
import SwiftUI

struct RollView: View {
    let model: ViewModel
    /// The page is up; `cameraNext`: it is being left for the camera page, which has the phone's camera already.
    let active: Bool, cameraNext: Bool
    /// To the wall, and over to the phone's camera.
    let close: () -> Void
    let toCamera: () -> Void
    @State private var stage = RollStage()
    @State private var choosing = false
    @AppStorage(RollSounds.key) private var sound = true
    @AppStorage("SpektraLab.rollHints") private var hints = true
    @Environment(\.scenePhase) private var phase

    var body: some View {
        SidewaysPage { size, edges, upright in page(size, edges, upright) }
        .onAppear { stage.wake() }
        .onDisappear { stage.sleep() }
        .onChange(of: phase) { _, now in if now == .active { stage.wake() } else { stage.save() } }
        .task(id: active && stage.ready && stage.shooting) { await stage.runCamera(active && stage.ready && stage.shooting, next: cameraNext) }
        .modifier(CameraInterruptions(session: CameraController.shared.session, active: active && stage.shooting, problem: $stage.problem) { stage.problem = await CameraController.shared.start() })
        // Camera Control and the volume buttons: the release, down and up.
        .onCameraCaptureEvent(isEnabled: active && stage.shooting) { event in
            switch event.phase {
            case .began: stage.quiet = CACurrentMediaTime(); stage.press()
            default: stage.liftButton(); stage.bubble = nil
            }
        }
        .onChange(of: stage.ready) { _, now in if now, !stage.cassetteIn { stage.empty() } }       // a visit cut short left some behind
        .onChange(of: stage.shooting) { _, now in
            if !now { Task { try? await Task.sleep(for: .seconds(0.9)); if !stage.shooting { stage.lower() } } }        // the roll is full: down from the eye
        }
        .onChange(of: stage.lost) { _, now in
            guard now != nil else { return }
            Task { try? await Task.sleep(for: .seconds(5)); if stage.lost == now { stage.lost = nil } }
        }
    }

    private func page(_ size: CGSize, _ edges: EdgeInsets, _ upright: Bool) -> some View {
        ZStack {
            SceneView(world: stage.ready ? stage.world : nil) { [stage] in stage.tick($0) }
                .task { stage.model = model; await stage.build(label: label) }
            .allowsHitTesting(false)
            .opacity(stage.ready ? 1 : 0)
            .animation(.easeOut(duration: 0.6), value: stage.ready)
            if !stage.ready, stage.failed == nil { Image(systemName: "film").font(.system(.title)).foregroundStyle(Color.labDim).symbolEffect(.pulse).accessibilityLabel(String(localized: "正在打开")) }
            if hints, stage.ready, !choosing { RollGuide(stage: stage) }
            RollFinder(stage: stage, size: size, edges: edges)
                .opacity(stage.raised ? 1 : 0)
                .animation(stage.raised ? .easeOut(duration: 0.3).delay(0.38) : .easeIn(duration: 0.22), value: stage.raised)
                .allowsHitTesting(false)
            touch
            chrome.padding(edges).padding(EdgeInsets(top: 14, leading: 12, bottom: 14, trailing: 12))
            if let failed = stage.failed {
                Text(failed).font(.system(.footnote)).foregroundStyle(Color.labCream).padding()
            }
        }
        .onChange(of: size, initial: true) { stage.size = size; stage.turned = upright }
        .onChange(of: edges, initial: true) { stage.edges = edges }
    }

    private var touch: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if choosing { return }
                    if stage.hand == nil, v.translation == .zero { stage.began(v.startLocation) }
                    stage.moved(v.location)
                }
                .onEnded { _ in
                    if choosing { withAnimation(.snappy) { choosing = false } } else { stage.ended() }
                })
            .accessibilityElement()
            .accessibilityLabel(String(localized: "胶片相机"))
            .accessibilityValue(help)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { stage.help() }
    }

    private var chrome: some View {
        VStack {
            HStack(alignment: .top) {
                if stage.raised { icon("chevron.down", String(localized: "放下相机"), action: stage.lower) } else {
                    icon("xmark", String(localized: "关闭"), action: close)
                    CameraModeRow(items: [(String(localized: "普通相机"), false, toCamera), (String(localized: "胶片相机"), true, {})])
                        .padding(.top, 5).padding(.leading, 6)
                    corner(waiting == 0 ? String(localized: "暗房") : String(localized: "暗房 · \(waiting) 卷"), "drop") { model.capture.shelfRequested = true }.fixedSize()
                }
                Spacer()
                if let bubble = stage.bubble ?? stage.lost {
                    Text(bubble)
                        .font(.system(.title2, design: .monospaced, weight: .semibold))
                        .foregroundStyle(Color.labCream)
                        .contentTransition(.numericText())
                        .padding(.horizontal, 18).frame(height: 44)
                        .labGlassNote(in: Capsule())
                        .transition(.opacity)
                }
                Spacer()
                if !stage.raised {
                icon(hints ? "lightbulb.fill" : "lightbulb.slash", hints ? String(localized: "隐藏提示") : String(localized: "显示提示")) { hints.toggle() }
                icon(sound ? "speaker.wave.2.fill" : "speaker.slash.fill", sound ? String(localized: "关闭机械声") : String(localized: "打开机械声")) { sound.toggle() }
                }
            }
            .animation(.snappy(duration: 0.2), value: stage.bubble)
            Spacer()
            ZStack(alignment: .bottom) {
                if choosing {
                    shelf.transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    RollFoot(hint: hints && stage.ready ? hint : nil) {
                        if !stage.cassetteIn, stage.ready { filmButton.transition(.opacity) }
                        if canTurn, !stage.raised { turnButton.transition(.opacity) }
                    } right: {
                        if stage.shooting, !stage.raised, stage.ready { corner(String(localized: "取景框"), "viewfinder", stage.raise).transition(.opacity) }
                        if stage.finished, let out = stage.roll {
                            corner(String(localized: "放到架子上"), "tray.and.arrow.down") { model.capture.putDown = out; model.capture.shelfRequested = true }.transition(.opacity)
                            RollCorner(title: String(localized: "去冲胶卷"), symbol: "drop", strong: true) { model.capture.darkroomRequested = out }.transition(.opacity)
                        }
                        if stage.problem != nil, AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                            corner(String(localized: "打开设置"), "gear") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                        }
                    }
                }
            }
            .animation(.snappy, value: stage.cassetteIn)
        }
    }

    /// The rolls on the darkroom's shelf.
    private var waiting: Int { model.capture.waiting.count }

    /// With film on its way through it, the base can be got at any time: a roll may be rewound before its end.
    private var canTurn: Bool {
        switch stage.step { case .blank, .wind, .shoot, .end: stage.ready; default: false }
    }

    private var turnButton: some View {
        corner(stage.under ? String(localized: "翻回来") : String(localized: "提前收卷"), "arrow.trianglehead.2.clockwise.rotate.90", stage.turnOver)
    }

    private func corner(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View { RollCorner(title: title, symbol: symbol, action: action) }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View { RollIcon(symbol: symbol, label: label, action: action) }

    // MARK: the line of help

    private var hint: RollHint { RollHint(text: help, show: stage.help) }

    /// Behind the number where it does not tell how much film there is.
    private var left: String { stage.left.map { " · " + String(localized: "这卷还剩 \($0) 张") } ?? "" }

    private var help: String {
        if stage.under, stage.step != .end { return String(localized: "按下 R 就提前倒片收卷；翻回来可以接着拍") }
        if stage.finished { return stage.roll != nil ? String(localized: "拍完了。不急着冲，可以先放到架子上") : String(localized: "收好了。想再拍一卷，把暗盒放回去") }
        if stage.shooting, let problem = stage.problem { return problem }
        if stage.raised, stage.step == .shoot {
            switch stage.advice {
            case .over: return String(localized: "指针偏上，会太亮：快门调快，或把光圈数字调大")
            case .under: return String(localized: "指针偏下，会太暗：快门调慢，或把光圈数字调小")
            case .focus: return String(localized: "左右拖画面对焦，让中间的重影合在一起")
            case .none, .good: break
            }
        }
        return switch stage.step {
        case .openBack: String(localized: "拉起左边的倒片钮，打开后盖")
        case .insert: String(localized: "把暗盒放进左边的暗盒仓")
        case .hook: String(localized: "捏住片头，拉到右边的收片轴")
        case .windOpen: String(localized: "拨一下过片扳手，看胶片有没有卷上去")
        case .close: String(localized: "卷上了。合上后盖")
        case .fogging: String(localized: "胶片还没倒回去，外面这几圈漏光了。快合上后盖")
        case .blank(fire: true): String(localized: "前两张是空拍：按快门")
        case .blank(fire: false): String(localized: "过片，直到计数器走到 1")
        case .notCaught: String(localized: "倒片钮没有跟着转：片头没挂上。打开后盖再来一次")
        case .wind: String(localized: "把扳手向外拨到底，过片")
        case .shoot: stage.raised ? String(localized: "第 \(stage.frame ?? 1) 张，可以按快门了") + left : String(localized: "第 \(stage.frame ?? 1) 张。点“取景框”，把相机举到眼前")
        case .end: String(localized: "扳手拨不动，这一卷拍完了。按下底面的倒片按钮")
        case .crank: String(localized: "顺时针画圈转摇把，看着胶片收回暗盒")
        case .openToTake: String(localized: "片头松开了。拉起倒片钮，打开后盖")
        case .take: String(localized: "把暗盒拖出来，放到左边桌上")
        }
    }

    // MARK: the film

    private func label(_ film: String, _ length: Int) -> RollLabel {
        RollLabel(model.catalog.stock(film) ?? Stock(id: film, name: film, support: .film, type: .negative), length: length)
    }

    private var filmButton: some View {
        Button { withAnimation(.snappy) { choosing = true } } label: {
            HStack(spacing: 10) {
                if let s = model.catalog.stock(stage.film) { StockArtwork(stock: s).frame(width: 26, height: 32) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.catalog.stock(stage.film)?.name ?? stage.film).font(.system(.footnote, weight: .semibold))
                    Text(String(localized: "\(stage.length) 张装 · 换一卷")).font(.system(.caption2)).foregroundStyle(Color.labDim)
                }
                .foregroundStyle(Color.labCream)
            }
            .padding(.leading, 12).padding(.trailing, 16).frame(minHeight: 48)
            .labGlassInteractive(in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(model.catalog.stock(stage.film)?.name ?? stage.film).font(.system(.footnote, weight: .semibold)).foregroundStyle(Color.labCream)
                Spacer()
                ForEach([RollState.trial, 12, 24, 36], id: \.self) { n in
                    Button { pick(stage.film, n) } label: {
                        Text(n == RollState.trial ? String(localized: "体验 \(n) 张") : String(localized: "\(n) 张装")).font(.system(.footnote, weight: .semibold))
                            .foregroundStyle(n == stage.length ? Color.black : Color.labCream)
                            .padding(.horizontal, 14).frame(height: 34)
                            .background(n == stage.length ? Color.labRed : Color.white.opacity(0.08), in: Capsule())
                            .padding(.vertical, 5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(n == stage.length ? .isSelected : [])
                }
            }
            ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.filmsFavouritesFirst) { film in
                        Button { pick(film.id, stage.length) } label: {
                            StockArtwork(stock: film).frame(width: 52, height: 60).padding(7)
                                .background(Color.white.opacity(film.id == stage.film ? 0.16 : 0.05), in: RoundedRectangle(cornerRadius: 10))
                                .overlay { if film.id == stage.film { RoundedRectangle(cornerRadius: 10).stroke(Color.labRed, lineWidth: 1.5) } }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(film.name)
                        .accessibilityAddTraits(film.id == stage.film ? .isSelected : [])
                    }
                }
                .padding(2)
            }
            .onAppear { reader.scrollTo(stage.film, anchor: .center) }
            }
        }
        .padding(14)
        .frame(maxWidth: 720)
        .labGlassNote(in: RoundedRectangle(cornerRadius: 22))
    }

    private func pick(_ film: String, _ length: Int) {
        guard film != stage.film || length != stage.length else { return }
        stage.choose(film, length: length, label(film, length))
    }
}
