//  CameraPieces.swift — the camera page's pieces: preview layer bridge, histogram, grid, level, roll / paper /
//  format sheets, the aperture-blade opening and the empty-film mark. Split out of CameraView.swift (2026-12-03).

import AVFoundation
import AVKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

// MARK: - pieces

/// The camera's live picture; a tap reports the point on the view and on the sensor.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var tap: (CGPoint, CGPoint) -> Void = { _, _ in }
    /// As in Camera: a vertical drag on the picture moves the exposure (`nil` when it ends; else the points dragged,
    /// up positive), and a long press locks focus and exposure at the point.
    var drag: (CGFloat?) -> Void = { _ in }
    var hold: (CGPoint, CGPoint) -> Void = { _, _ in }
    /// Two fingers pinching: the scale since they landed, `nil` when they lift.
    var pinch: (CGFloat?) -> Void = { _ in }
    /// Where controls float over the picture (its own coordinates): no focus, exposure drag or lock starts there, or
    /// the recognizers took the taps meant for the lens stops (2026-12-07).
    var blocked: [CGRect] = []
    /// 视频: the whole frame inside the box, not cropped to it.
    var fit = false

    final class PreviewView: UIView, UIGestureRecognizerDelegate {
        var blocked: [CGRect] = []
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        // SwiftUI buttons drawn over this view (lens stops, preview switch, shelf) lose the UIKit hit test to it:
        // a press showed but never fired. Inside their frames the touch goes past this view to SwiftUI.
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            blocked.contains(where: { $0.contains(convert(point, to: nil)) }) ? nil : super.hitTest(point, with: event)
        }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var tap: (CGPoint, CGPoint) -> Void = { _, _ in }
        var drag: (CGFloat?) -> Void = { _ in }
        var hold: (CGPoint, CGPoint) -> Void = { _, _ in }
        var pinch: (CGFloat?) -> Void = { _ in }
        @objc func pinched(_ g: UIPinchGestureRecognizer) {
            switch g.state {
            case .began, .changed: pinch(g.scale)
            default: pinch(nil)
            }
        }
        @objc func tapped(_ g: UITapGestureRecognizer) {
            let p = g.location(in: self)
            tap(p, preview.captureDevicePointConverted(fromLayerPoint: p))
        }
        @objc func panned(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began, .changed: drag(-g.translation(in: self).y)
            default: drag(nil)
            }
        }
        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began else { return }
            let p = g.location(in: self)
            hold(p, preview.captureDevicePointConverted(fromLayerPoint: p))
        }
        /// Vertical starts only: a sideways or pinching hand is not changing the exposure.
        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            let at = g.location(in: nil)      // `blocked` is in window coordinates
            if blocked.contains(where: { $0.contains(at) }) { return false }
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: self)
            return abs(v.y) > abs(v.x)
        }
        /// The pinch to zoom runs beside these.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other is UIPinchGestureRecognizer
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        let tap = UITapGestureRecognizer(target: view, action: #selector(PreviewView.tapped(_:)))
        tap.delegate = view
        view.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: view, action: #selector(PreviewView.panned(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = view
        view.addGestureRecognizer(pan)
        let press = UILongPressGestureRecognizer(target: view, action: #selector(PreviewView.held(_:)))
        press.minimumPressDuration = 0.6
        press.delegate = view
        view.addGestureRecognizer(press)
        let pinch = UIPinchGestureRecognizer(target: view, action: #selector(PreviewView.pinched(_:)))
        pinch.delegate = view
        view.addGestureRecognizer(pinch)
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.tap = tap
        view.drag = drag
        view.hold = hold
        view.pinch = pinch
        view.blocked = blocked
        view.preview.videoGravity = fit ? .resizeAspect : .resizeAspectFill
    }
}

/// The camera taken away (a call, another window beside this one, heat) or its session failed: said over the
/// viewfinder instead of a frozen picture, and taken back when it can be.
struct CameraInterruptions: ViewModifier {
    let session: AVCaptureSession
    let active: Bool
    @Binding var problem: String?
    let restart: () async -> Void

    private func on(_ name: Notification.Name) -> some Publisher<Notification, Never> {
        NotificationCenter.default.publisher(for: name, object: session).receive(on: DispatchQueue.main)
    }

    func body(content: Content) -> some View {
        content
            .onReceive(on(AVCaptureSession.wasInterruptedNotification)) { note in
                let reason = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int)
                    .flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
                NSLog("SpektraLab capture: interrupted (%d)", reason?.rawValue ?? -1)
                switch reason {
                case .videoDeviceInUseByAnotherClient, .audioDeviceInUseByAnotherClient:
                    problem = String(localized: "相机正被别的 App 或通话占用，结束后会自动恢复")
                case .videoDeviceNotAvailableWithMultipleForegroundApps:
                    problem = String(localized: "分屏时系统不让用相机，把 Spektra Cam 放到全屏再拍")
                case .videoDeviceNotAvailableDueToSystemPressure:
                    problem = String(localized: "手机太热，系统暂停了相机，凉一会儿会自动恢复")
                default: break           // in the background: it comes back by itself
                }
            }
            .onReceive(on(AVCaptureSession.interruptionEndedNotification)) { _ in problem = nil }
            .onReceive(on(AVCaptureSession.runtimeErrorNotification)) { note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
                NSLog("SpektraLab capture: session error %@", String(describing: error))
                // The media services restarted under the app: the session only has to be started again.
                if error?.code == .mediaServicesWereReset {
                    if active { Task { await restart() } }
                } else if active, problem == nil {
                    problem = String(localized: "相机出错了，回到图库再打开一次：\(error?.localizedDescription ?? "")")
                }
            }
    }
}

struct HistogramView: View {
    let bins: [Float]
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6), with: .color(.white.opacity(0.06)))
            guard bins.count > 1 else { return }
            var p = Path()
            p.move(to: CGPoint(x: 0, y: size.height))
            for (i, v) in bins.enumerated() {
                p.addLine(to: CGPoint(x: size.width * CGFloat(i) / CGFloat(bins.count - 1),
                                      y: size.height * (1 - CGFloat(v) * 0.9)))
            }
            p.addLine(to: CGPoint(x: size.width, y: size.height))
            ctx.fill(p, with: .color(.white.opacity(0.45)))
        }
        .accessibilityHidden(true)
    }
}

struct GridLines: View {
    var body: some View {
        GeometryReader { g in
            Path { p in
                for i in 1...2 {
                    let x = g.size.width * CGFloat(i) / 3, y = g.size.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: g.size.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
                }
            }
            .stroke(Color.white.opacity(0.25), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

/// A horizon line that turns with the phone, and goes the app's amber when it is level. It always lies as it really is:
/// laid straight within 1° (until 2027-01-01), it called a picture up to 1° crooked level.
struct LevelLine: View {
    let roll: Double
    var body: some View {
        // Nearest of the four ways to hold the phone.
        let target = (roll / 90).rounded() * 90
        let off = roll - target
        let flat = abs(off) < 0.5
        HStack(spacing: 6) {
            Rectangle().frame(width: 12, height: 1.5)
            Rectangle().frame(width: 90, height: 1.5).rotationEffect(.degrees(-off))
            Rectangle().frame(width: 12, height: 1.5)
        }
        .foregroundStyle(flat ? Color.labRed : Color.white.opacity(0.7))
        .rotationEffect(.degrees(-target))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The roll grid, kept out of the camera's own redraws: the level meter and the status poll redraw
/// `CameraView` many times a second, and a sheet rebuilt under a scroll made scrolling back up stutter.
struct RollSheet: View, @MainActor Equatable {
    let model: ViewModel
    let current: String
    let pick: (String) -> Void
    static func == (a: Self, b: Self) -> Bool { a.current == b.current }
    var body: some View { StockBrowser(model: model, papers: false, current: current, pickFilm: pick) }
}

/// The live histogram's bins, watched only by the histogram itself (not the whole camera page).
@MainActor
final class HistogramFeed: ObservableObject {
    @Published var bins: [Float] = []
}

struct HistogramFeedView: View {
    @ObservedObject var feed: HistogramFeed
    var body: some View { HistogramView(bins: feed.bins) }
}

/// The shutter's disc: dimmed with a spinner while the camera is busy with the last shot and takes no press. On its own,
/// so the page is not drawn again for it.
struct ShutterDisc: View {
    let gate: ShutterGate
    let film: Bool
    let blink: Bool
    /// The self-timer: its seconds stand on the disc, a cross while they run.
    var delay = 0
    var counting = false
    var turn = 0.0
    var body: some View {
        ZStack {
            Circle().fill(Color.labCream.opacity(gate.busy ? 0.4 : 1)).frame(width: 62, height: 62)
            if gate.busy {
                ProgressView().tint(.white)
            } else if delay > 0 {
                Group { if counting { Image(systemName: "xmark") } else { Text("\(delay)") } }
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(.black)
                    .rotationEffect(.degrees(turn))
            } else {
                Circle().fill(Color.labRed).frame(width: 10, height: 10).opacity(film ? 1 : 0).scaleEffect(blink ? 0.85 : 1)
            }
        }
        .animation(.easeOut(duration: 0.15).delay(gate.busy ? 0.2 : 0), value: gate.busy)     // no flicker when it is over at once
    }
}

struct LevelOverlay: View {
    @ObservedObject var level: LevelMeter
    var body: some View { if let roll = level.roll { LevelLine(roll: roll) } }
}

/// The 相纸 chip: opens `PaperSheet`. Apart from the camera page and equal by what it shows, so the page's frequent
/// redraws (its readouts) leave it alone. A system menu was used first: its frosted backdrop blurred the live
/// viewfinder behind it, and ghosted and flashed while scrolled (worse right after a roll change, as the film preview
/// reloads), so the list is an opaque sheet.
struct PaperMenu: View, @MainActor Equatable {
    /// As a row across the card.
    var row = false
    struct Item: Equatable, Identifiable { let id: String; let name: String }
    /// The roll it picks for: part of equality, or two films with the same paper line (every Fuji on Crystal
    /// Archive) kept the first one's `pick`, and a paper picked for the second went to the first.
    let film: String
    let title: String
    let current: String
    let papers: [Item]
    let recommended: [String]
    let pick: (String) -> Void
    let save: () -> Void
    @State private var open = false
    @Environment(\.labWindowSize) private var windowSize
    @Environment(\.labBare) private var bare

    static func == (a: PaperMenu, b: PaperMenu) -> Bool {
        a.film == b.film && a.title == b.title && a.current == b.current && a.papers == b.papers && a.recommended == b.recommended
    }

    var body: some View {
        Button { open = true } label: {
            if row { CardRow(title: String(localized: "相纸"), value: title, opens: true) } else {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.system(.footnote, weight: .medium))
            .foregroundStyle(Color.labCream.opacity(0.85))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color.white.opacity(bare ? 0 : 0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(bare ? 0 : 0.14), lineWidth: 1))
            .padding(.vertical, 6)                 // a 44 pt target round the 32 pt chip
            .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "\(title)，点按更换"))
        .anchoredPanel(isPresented: $open, anchored: LabLayout.isWide(windowSize.width),
                       arrowEdge: .top) {        // the chip sits under the viewfinder: open above it
            PaperSheet(current: current, papers: papers, recommended: recommended,
                       pick: { pick($0); open = false },
                       save: { open = false; save() })
                .statusBarHidden(true)   // a sheet sets the status bar itself: keep the camera's hidden
        }
        #if DEBUG
        .task { if DebugHooks.papers { try? await Task.sleep(for: .seconds(2)); open = true } }
        #endif
    }
}

/// 拍摄格式: every size this lens offers, each with what it is for, grouped by format.
struct FormatSheet: View {
    let modes: [CaptureMode]
    /// A film is loaded and HEIF is the format: the sheet says what that costs.
    var heifOnFilm = false
    let isOn: (CaptureMode) -> Bool
    let pick: (CaptureMode) -> Void

    private static let order: [(CameraController.Format, String, String)] = [
        (.proRAW, String(localized: "ProRAW · 推荐"), String(localized: "多帧合成、降噪，和原相机一样干净，但留下的是原始光线：胶片按它曝光、显影，颜色和影调才对；不装胶卷时，存进「照片」后也能大幅调整、拉回高光。缺点是文件大（1200 万约 20 MB，4800 万约 75 MB）；装胶卷时成片导出后，底片按「底片保留」天数清理。")),
        (.raw, String(localized: "RAW · 没有 ProRAW 的机型用"), String(localized: "只读传感器的一帧，不合成、不降噪、不锐化，1200 万像素，约 10 MB。颜色和影调和 ProRAW 一样对，白天光线足时很好；暗光和长焦下噪点很多。没有 ProRAW 的机型选 ProRAW 时会用它。")),
        (.heif, String(localized: "HEIF · 不推荐"), String(localized: "苹果已经处理好的成品照片：对比、饱和度、锐化和暗部提亮都已经做进去了，撤不回来。缺点：① 装胶卷冲洗时这些处理会再叠加一遍，颜色太艳、锐化太重、暗部发黑；② 不装胶卷时，后期调整空间小，过曝的高光拉不回来，大幅调色容易出现色带；③ 苹果的处理每代手机、每个系统版本都不一样，同一卷胶片的效果不稳定。唯一的优点是文件小（约 2–10 MB），手机空间紧张时才用。")),
    ]

    var body: some View {
        NavigationStack {
            List {
                if heifOnFilm {
                    Section {
                        Label(String(localized: "装着胶卷在用 HEIF 拍：苹果的对比、饱和度和锐化会被胶片再叠加一遍，成片会偏艳、偏锐。想要胶片原本的颜色，选 ProRAW 或 RAW。"),
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Color.labRed)
                    }
                }
                ForEach(Self.order, id: \.0) { item in
                    let (format, title, note) = item
                    let rows = modes.filter { $0.format == format }
                    if !rows.isEmpty {
                        Section {
                            ForEach(rows) { mode in
                                Button { pick(mode) } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(mode.title).foregroundStyle(Color.labCream)
                                            Text(mode.detail).font(.caption).foregroundStyle(Color.labCream.opacity(0.5))
                                        }
                                        Spacer()
                                        if isOn(mode) { Image(systemName: "checkmark").foregroundStyle(Color.labRed) }
                                    }
                                }
                                .accessibilityAddTraits(isOn(mode) ? .isSelected : [])
                            }
                        } header: {
                            Text(title)
                        } footer: {
                            Text(note)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(String(localized: "拍摄格式"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}

/// The papers, the film's recommended ones first.
struct PaperSheet: View {
    let current: String
    let papers: [PaperMenu.Item]
    let recommended: [String]
    let pick: (String) -> Void
    let save: () -> Void

    var body: some View {
        let top = recommended.compactMap { id in papers.first { $0.id == id } }
        let rest = papers.filter { !recommended.contains($0.id) }
        NavigationStack {
            List {
                if !top.isEmpty {
                    Section(String(localized: "这卷胶片推荐")) { ForEach(top) { row($0) } }
                }
                Section(top.isEmpty ? String(localized: "相纸") : String(localized: "其他相纸")) { ForEach(rest) { row($0) } }
                Section {
                    Button(action: save) { Label(String(localized: "把胶卷和这张相纸存为组合…"), systemImage: "star") }
                } footer: {
                    Text(String(localized: "推荐相纸里选的那张会记住，下次拍这卷还用它；推荐以外的只在这次拍摄有效。"))
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(String(localized: "相纸"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ paper: PaperMenu.Item) -> some View {
        Button { pick(paper.id) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(paper.name).foregroundStyle(Color.labCream)
                    if let words = StockCatalog.shared.stock(paper.id)?.character { Text(words).font(.caption).foregroundStyle(Color.labDim) }
                }
                Spacer()
                if paper.id == current { Image(systemName: "checkmark").foregroundStyle(Color.labRed) }
            }
        }
        .accessibilityAddTraits(paper.id == current ? .isSelected : [])
    }
}


/// A lens aperture of seven blades: the hole a heptagon that grows and turns as `open` goes 0 → 1 (closed to past
/// the corners of the rectangle). Filled even-odd it is the blades; `edgesOnly` draws each blade's leading edge.
struct ApertureBlades: Shape {
    var open: CGFloat
    var edgesOnly = false
    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let n = 7
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let reach = hypot(rect.width, rect.height) / 2 / cos(.pi / CGFloat(n)) + 2   // the hole's corners past the view's
        let r = max(0.5, reach * open)
        let turn = (1 - open) * 0.9                                                      // radians, the blades' swing
        let corners = (0..<n).map { i -> CGPoint in
            let a = turn + CGFloat(i) * 2 * .pi / CGFloat(n) - .pi / 2
            return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        }
        var p = Path()
        if edgesOnly {
            // Each blade's edge: along a side of the hole and on past its corner, out of the view.
            for i in 0..<n {
                let a = corners[i], b = corners[(i + 1) % n]
                let d = CGPoint(x: b.x - a.x, y: b.y - a.y), len = max(hypot(d.x, d.y), 0.001)
                let far = CGPoint(x: b.x + d.x / len * reach * 2, y: b.y + d.y / len * reach * 2)
                p.move(to: a); p.addLine(to: far)
            }
            return p
        }
        p.addRect(rect.insetBy(dx: -2, dy: -2))
        p.addLines(corners); p.closeSubpath()
        return p
    }
}


/// The last-shot button before any shot: where it goes — the 底片 tab's own icon, so it reads as "the library"
/// (a drawn piece of unexposed film was pretty but said nothing about where a tap leads).
struct EmptyFilmMark: View {
    var body: some View {
        ZStack {
            Color.white.opacity(0.07)
            Image(systemName: "photo.stack")
                .font(.system(.title3, weight: .medium))
                .foregroundStyle(Color.labCream.opacity(0.75))
        }
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// Camera's zoom dial: while a hand zooms (a drag along the stops, a pinch) a dark half-disc rises from the
/// viewfinder's foot, its rim ticked (a tick a tenth of a doubling, the stops long and named along the rim, the lenses'
/// millimetres under them) and turning under a fixed amber index at the top that reads the zoom and its millimetres.
/// The rim moves `pointsPerDoubling` per doubling, as fast as the finger drags.
struct ZoomDial: View {
    let focal: Double                 // mm now
    let range: ClosedRange<Double>    // mm
    let stops: [Double]               // mm
    let lenses: [Double]              // mm: the stops that are a lens (their millimetres are shown)
    let label: (Double) -> String
    static let pointsPerDoubling: Double = 60

    var body: some View {
        Canvas { ctx, size in
            let w = Double(size.width), top = 10.0
            let r = w * 0.56
            let c = CGPoint(x: w / 2, y: top + r)
            let perDoubling = Self.pointsPerDoubling / r            // radians
            let reach = 1.25                                        // radians either side worth drawing
            func at(_ angle: Double, _ radius: Double) -> CGPoint {
                CGPoint(x: c.x + radius * sin(angle), y: c.y - radius * cos(angle))
            }
            func angle(_ mm: Double) -> Double { log2(mm / focal) * perDoubling }
            func fade(_ a: Double) -> Double { max(0, 1 - pow(abs(a) / reach, 3)) }

            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.black.opacity(0.45)))

            // Fine ticks, a tenth of a doubling apart, over the zoom's whole range.
            var d = (log2(range.lowerBound) * 10).rounded(.up) / 10
            while d <= log2(range.upperBound) + 1e-9 {
                let a = angle(pow(2, d))
                if abs(a) < reach {
                    var t = Path(); t.move(to: at(a, r - 3)); t.addLine(to: at(a, r - 11))
                    ctx.stroke(t, with: .color(.white.opacity(0.5 * fade(a))), lineWidth: 1)
                }
                d += 0.1
            }
            // The stops: long ticks, their names along the rim, a lens's millimetres under it.
            for mm in stops {
                let a = angle(mm)
                guard abs(a) < reach else { continue }
                let o = fade(a)
                var t = Path(); t.move(to: at(a, r - 3)); t.addLine(to: at(a, r - 19))
                ctx.stroke(t, with: .color(.white.opacity(o)), lineWidth: 1.5)
                guard abs(log2(mm / focal)) > 0.3 else { continue }       // the index's own reading stands there
                var g = ctx
                g.translateBy(x: at(a, r - 34).x, y: at(a, r - 34).y)
                g.rotate(by: .radians(a))
                g.draw(Text(label(mm)).font(.system(.callout, design: .monospaced, weight: .semibold))
                        .foregroundStyle(.white.opacity(o)), at: .zero)
                if lenses.contains(mm) {
                    g.draw(Text("\(Int(mm.rounded()))MM").font(.system(.caption2, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5 * o)), at: CGPoint(x: 0, y: 17))
                }
            }
            // The index: a small amber wedge on the rim at the top.
            var wedge = Path()
            wedge.move(to: CGPoint(x: c.x - 5, y: top - 2)); wedge.addLine(to: CGPoint(x: c.x + 5, y: top - 2))
            wedge.addLine(to: CGPoint(x: c.x, y: top + 8)); wedge.closeSubpath()
            ctx.fill(wedge, with: .color(Color.labRed))
            ctx.draw(Text(label(focal) + "×").font(.system(.title3, design: .monospaced, weight: .semibold))
                        .foregroundStyle(Color.labRed), at: CGPoint(x: c.x, y: top + 34))
            ctx.draw(Text("\(Int(focal.rounded()))MM").font(.system(.caption, weight: .semibold))
                        .foregroundStyle(Color.labRed), at: CGPoint(x: c.x, y: top + 56))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Camera's tick ruler for a setting: ticks a `tick` apart (longer every `major`) sliding under a fixed amber index;
/// a drag moves the value `spacing` points a tick, snapped to the ticks, with a light tick in the hand at each one.
struct TickScrubber: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let tick: Double
    let major: Double
    var spacing: CGFloat = 10
    var height: CGFloat = 36
    var feedback = true
    @State private var from: Double?

    var body: some View {
        Canvas { ctx, size in
            let mid = size.width / 2, h = size.height
            let half = Double(mid / spacing) + 1
            var n = ((value - half * tick) / tick).rounded(.up)
            while n * tick <= value + half * tick {
                let v = n * tick
                if v >= range.lowerBound - 1e-9 && v <= range.upperBound + 1e-9 {
                    let x = mid + CGFloat((v - value) / tick) * spacing
                    let big = abs(v / major - (v / major).rounded()) < 1e-6
                    let len = h * (big ? 0.56 : 0.33)
                    var t = Path(); t.move(to: CGPoint(x: x, y: (h - len) / 2)); t.addLine(to: CGPoint(x: x, y: (h + len) / 2))
                    ctx.stroke(t, with: .color(.white.opacity(big ? 0.9 : 0.45)), lineWidth: big ? 1.5 : 1)
                }
                n += 1
            }
            var index = Path(); index.move(to: CGPoint(x: mid, y: 2)); index.addLine(to: CGPoint(x: mid, y: h - 2))
            ctx.stroke(index, with: .color(Color.labRed), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                                     .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .frame(height: height)
        .contentShape(Rectangle())
        .touch(OneWayPan(begins: { abs($0.x) >= abs($0.y) }, moved: { way in
            let start = from ?? value
            from = start
            let raw = start - Double(way.x / spacing) * tick
            value = min(max((raw / tick).rounded() * tick, range.lowerBound), range.upperBound)
        }, ended: { _ in from = nil }))
        .sensoryFeedback(.selection, trigger: Int((value / tick).rounded())) { _, _ in feedback && from != nil }
        .accessibilityElement()
        .accessibilityAdjustableAction { dir in
            value = min(max(value + (dir == .increment ? tick : -tick), range.lowerBound), range.upperBound)
        }
    }
}

/// A part of the page drawn by itself: what its content reads (`CameraController.Meter`) draws this again, and not the page.
struct Live<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// What and which: a row across the camera's card.
struct CardRow: View {
    let title: String, value: String
    var opens = false
    var body: some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(Color.labDim)
            Spacer(minLength: 0)
            Text(value).foregroundStyle(Color.labCream).truncationMode(.middle)
            if opens { Image(systemName: "chevron.up.chevron.down").font(.system(.caption2, weight: .semibold)).foregroundStyle(Color.labDim) }
        }
        .font(.system(.subheadline, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(Color.white.opacity(opens ? 0.1 : 0.05), in: Capsule())
        .padding(.vertical, 2).contentShape(Rectangle()).padding(.vertical, -2)
    }
}

/// A card that comes up from under the screen's edge, goes down with a finger from anywhere on it (its buttons, rolls and ruler too), and
/// away when let go on its way down. Core Animation moves it, whatever the main thread is at: moved by SwiftUI, the strip of rolls in it was worked
/// out anew for every frame, and 3–5 of them came 15–25 ms late (17 Pro Max).
struct RisingCard<Content: View>: UIViewControllerRepresentable {
    let open: Bool
    let close: () -> Void
    let content: Content

    struct Inside: View {
        let environment: EnvironmentValues
        let content: Content
        var body: some View { content.environment(\.self, environment) }
    }

    final class Host: UIViewController, UIGestureRecognizerDelegate {
        let inside: UIHostingController<Inside>
        var close: () -> Void = {}
        private(set) var open: Bool
        /// Further than the card's height: its ground goes on behind the home indicator.
        private let away = CGAffineTransform(translationX: 0, y: 280)
        private var speed: CGFloat = 0

        init(_ content: Inside, open: Bool) {
            inside = UIHostingController(rootView: content)
            self.open = open
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            inside.view.backgroundColor = .clear
            inside.safeAreaRegions = []         // it does not change as the card moves
            addChild(inside)
            view.addSubview(inside.view)
            inside.didMove(toParent: self)
            inside.view.transform = open ? .identity : away
            view.accessibilityElementsHidden = !open
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pull))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            inside.view.addGestureRecognizer(pan)
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            inside.view.bounds.size = view.bounds.size          // not its frame: it may be on its way
            inside.view.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        }

        func show(_ on: Bool) {
            guard on != open else { return }
            open = on
            view.accessibilityElementsHidden = !on
            settle()
        }
        /// `.labRoom`'s own curve, so it goes with the shutter and the stops.
        private func settle() {
            let to = open ? .identity : away, left = to.ty - inside.view.transform.ty
            UIView.animate(springDuration: 0.35, bounce: 0, initialSpringVelocity: left == 0 ? 0 : max(0, speed / left), options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.inside.view.transform = to
            }
            speed = 0
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let v = (g as? UIPanGestureRecognizer)?.velocity(in: nil) else { return true }
            return v.y > abs(v.x)
        }
        @objc private func pull(_ pan: UIPanGestureRecognizer) {
            let way = max(0, pan.translation(in: view).y)
            switch pan.state {
            case .began, .changed: inside.view.transform = CGAffineTransform(translationX: 0, y: way)
            case .ended, .cancelled, .failed:
                let v = pan.state == .ended ? pan.velocity(in: view).y : 0
                // Where it would come to rest (a scroll view's `.fast`).
                if way + v * 0.1 > 60 { speed = v; close() } else { settle() }
            default: break
            }
        }
    }

    func makeUIViewController(context: Context) -> Host { Host(Inside(environment: context.environment, content: content), open: open) }
    func updateUIViewController(_ host: Host, context: Context) {
        host.close = close
        withTransaction(context.transaction) { host.inside.rootView = Inside(environment: context.environment, content: content) }
        host.show(open)
    }
}

/// One finger's drag that takes only the way it is for (`begins`, by the finger's speed) and leaves the others to what is under or over it: the
/// card's ruler goes sideways, the card down.
struct OneWayPan: PageTouch {
    let begins: (CGPoint) -> Bool
    let moved: (CGPoint) -> Void
    /// The finger's speed as it let go; zero when the system took the touch away.
    let ended: (CGPoint) -> Void

    final class Keeper: TouchKeeper {
        var begins: (CGPoint) -> Bool = { _ in false }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            (g as? UIPanGestureRecognizer).map { begins($0.velocity(in: nil)) } ?? false
        }
    }

    func keeper() -> Keeper { Keeper() }
    func recognizer() -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        return pan
    }
    func update(_ pan: UIPanGestureRecognizer, _ keeper: Keeper) { keeper.begins = begins }
    func happened(_ pan: UIPanGestureRecognizer, at: CGPoint, _ keeper: Keeper) {
        switch pan.state {
        case .began, .changed: moved(pan.translation(in: nil))
        case .ended: ended(pan.velocity(in: nil))
        case .cancelled, .failed: ended(.zero)
        default: break
        }
    }
}
