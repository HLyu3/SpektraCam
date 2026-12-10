//  LightTableSheets.swift — the 添加 sheet, the export sheet, the loupe's long-press opener and the top-down loupe
//  model. Split out of LightTablePane.swift (2026-12-03).

import SwiftUI
import UniformTypeIdentifiers
import ImageIO

/// 添加: the library's photos, newest first, picked by a tap; 放上 n 张.
struct LightTableAddSheet: View {
    var model: ViewModel
    let onTable: Set<UUID>
    let room: Int
    let layDown: ([UUID]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [UUID] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(model.library) { photo in
                        let on = onTable.contains(photo.id), k = picked.firstIndex(of: photo.id)
                        Color.labPanel
                            .aspectRatio(1, contentMode: .fit)
                            .overlay { Image(uiImage: photo.thumbnail).resizable().scaledToFill() }
                            .overlay { if on { Color.black.opacity(0.55) } }
                            .overlay(alignment: .topTrailing) {
                                if let k {
                                    Text("\(k + 1)").font(.system(.caption2, weight: .bold)).foregroundStyle(.white)
                                        .frame(width: 22, height: 22).background(Color.labRed, in: Circle()).padding(5)
                                } else if on {
                                    Text(String(localized: "已在台上")).font(.system(.caption2, weight: .semibold)).padding(5)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                guard !on else { return }
                                if let k { picked.remove(at: k) } else if picked.count < room { picked.append(photo.id) }
                            }
                            .accessibilityLabel(model.filmName(for: photo.recipe.filmID))
                            .accessibilityAddTraits(k != nil ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 8)
            }
            .navigationTitle(picked.isEmpty ? String(localized: "添加到观片台") : String(localized: "已选 \(picked.count) 张"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "放上 \(picked.count) 张")) { layDown(picked); dismiss() }.disabled(picked.isEmpty)
                }
            }
            .background(Color.labInk.ignoresSafeArea())
        }
        .tint(Color.labRed)
        .preferredColorScheme(.dark)
    }
}

/// A long press beside the table's own gestures: it begins only when the finger stays put (a drag that starts
/// first carries the film instead). Once it has begun the table's other gestures are switched off until the finger
/// lifts, and the press reports where the finger is (nil when it lifts).
final class LongPressOpen: NSObject, UIGestureRecognizerDelegate {
    private let track: (CGPoint?) -> Void
    /// Whether a press may begin at all (the loupe tool on): off, it never begins, so it cancels no carry.
    private let enabled: () -> Bool
    private static var kept: [LongPressOpen] = []

    private init(_ track: @escaping (CGPoint?) -> Void, enabled: @escaping () -> Bool) { self.track = track; self.enabled = enabled }

    @MainActor static func attach(to view: UIView, enabled: @escaping () -> Bool = { true }, track: @escaping (CGPoint?) -> Void) {
        let target = LongPressOpen(track, enabled: enabled)
        kept.append(target)
        let press = UILongPressGestureRecognizer(target: target, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0.45
        press.allowableMovement = 8
        press.cancelsTouchesInView = false
        press.delegate = target
        view.addGestureRecognizer(press)
    }

    @MainActor @objc private func pressed(_ r: UILongPressGestureRecognizer) {
        guard let v = r.view else { return }
        let others = (v.gestureRecognizers ?? []).filter { $0 !== r }
        switch r.state {
        case .began:
            others.forEach { $0.isEnabled = false; $0.isEnabled = true }      // cancels a carry or a hold in progress
            track(r.location(in: v))
        case .changed:
            track(r.location(in: v))
        default:
            track(nil)
        }
    }

    func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { MainActor.assumeIsolated { enabled() } }
}


/// A light-table loupe seen from above, as the eye sees one standing on the film: the clear foot's rim round exactly
/// what the lens shows (`radius`, the 3× view's own footprint), a dark eyepiece ring over it with clear glass in
/// it, and a soft shadow — rings only, so the film under it stays in view.
struct LoupeModel: View {
    let radius: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2), r = radius
            func ring(_ rr: CGFloat) -> CGRect { CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2) }
            // Its shadow on the table, a little down and right of the foot (the light from above left).
            var shadow = ctx
            shadow.addFilter(.blur(radius: 5))
            shadow.stroke(Path(ellipseIn: ring(r + 2).offsetBy(dx: 3, dy: 4)), with: .color(.black.opacity(0.45)), lineWidth: 5)
            // The clear acrylic wall, seen from above as a band between the foot and the eyepiece: brighter where it
            // faces the light.
            let wall = Path(ellipseIn: ring(r)).subtracting(Path(ellipseIn: ring(r - 7)))
            ctx.fill(wall, with: .linearGradient(Gradient(colors: [.white.opacity(0.34), .white.opacity(0.06)]),
                                                 startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r)))
            ctx.stroke(Path(ellipseIn: ring(r)), with: .color(.white.opacity(0.7)), lineWidth: 1.2)
            ctx.stroke(Path(ellipseIn: ring(r - 7)), with: .color(.white.opacity(0.25)), lineWidth: 0.8)
            // The eyepiece rim: a thin dark knurled ring just inside the wall.
            let eye = Path(ellipseIn: ring(r - 7)).subtracting(Path(ellipseIn: ring(r - 11)))
            ctx.fill(eye, with: .color(Color(white: 0.08).opacity(0.85)))
            for i in 0..<48 {
                let a = CGFloat(i) / 48 * 2 * .pi
                var tick = Path()
                tick.move(to: CGPoint(x: c.x + (r - 10.5) * cos(a), y: c.y + (r - 10.5) * sin(a)))
                tick.addLine(to: CGPoint(x: c.x + (r - 7.5) * cos(a), y: c.y + (r - 7.5) * sin(a)))
                ctx.stroke(tick, with: .color(.white.opacity(0.14)), lineWidth: 0.7)
            }
            // The glass: clear, a faint cool tint and one reflection at the top left.
            ctx.fill(Path(ellipseIn: ring(r - 11)), with: .color(Color(red: 0.6, green: 0.75, blue: 0.9).opacity(0.06)))
            var glint = Path()
            glint.addArc(center: c, radius: r - 15, startAngle: .degrees(200), endAngle: .degrees(240), clockwise: false)
            ctx.stroke(glint, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

/// 导出观片台: the whole light box as one picture — its size, and whether the films are read sharp first.
struct LightTableExportSheet: View {
    var model: ViewModel
    let table: LightTableController?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("SpektraLab.tableExportEdge") private var edge = 4096
    @AppStorage("SpektraLab.tableExportSharp") private var sharp = true
    /// table (the lit light box), sheet (版面: the paper alone, with a scale), photos (只要照片), poster (海报).
    @AppStorage("SpektraLab.tableExportStyle") private var style = "table"
    @State private var working: String?

    private var styleNote: String {
        switch style {
        case "sheet": String(localized: "只有纸张和上面的照片，平整、没有灯箱，底边印着毫米刻度，适合打印成印样。")
        case "photos": String(localized: "照片按台上的摆放画在白底上，裁到照片周围，没有灯箱。")
        case "poster": String(localized: "亮着的观片台放在白纸上，下面一行写着日期和台上的胶片，适合分享。")
        default: String(localized: "连灯箱和桌面一起，像拍下整个观片台。")
        }
    }

    /// The table's paper at 300 dpi, long side.
    private var printEdge: Int {
        let mm = table.map { max($0.model.half.width, $0.model.half.height) * 2 * 1.08 } ?? 297
        return min(Int((mm / 25.4 * 300).rounded()), 8192)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "尺寸")) {
                    Picker(String(localized: "尺寸"), selection: $edge) {
                        Text(String(localized: "标准 · 2048 像素")).tag(2048)
                        Text(String(localized: "高清 · 4096 像素")).tag(4096)
                        Text(String(localized: "超大 · 8192 像素")).tag(8192)
                        Text(String(localized: "按纸张打印 · 300 dpi（\(printEdge) 像素）")).tag(-1)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    Picker(String(localized: "样式"), selection: $style) {
                        Text(String(localized: "整个观片台")).tag("table")
                        Text(String(localized: "版面")).tag("sheet")
                        Text(String(localized: "只要照片")).tag("photos")
                        Text(String(localized: "海报")).tag("poster")
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(styleNote)
                }
                Section {
                    Toggle(String(localized: "先冲好清晰版"), isOn: $sharp).tint(Color.labRed)
                } footer: {
                    Text(String(localized: "台上每张照片按导出尺寸重新读取；还没冲过清晰版的先冲一遍（每张几秒）。关掉更快，但放大看会软。"))
                }
                Section {
                    Button {
                        Task { await run() }
                    } label: {
                        HStack {
                            if working != nil { ProgressView().tint(Color.labCream) }
                            Text(working ?? String(localized: "导出并分享")).frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(working != nil || table == nil)
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(String(localized: "导出观片台"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "取消")) { dismiss() }.disabled(working != nil) } }
        }
        .preferredColorScheme(.dark)
    }

    private func run() async {
        guard let table else { return }
        let longEdge = edge > 0 ? edge : printEdge
        if sharp {
            // The films that have no sharp develop yet, made one by one (the engine has one session).
            let missing = table.filmsOnTable.filter { id in table.frame(id).map { LightTableFullRead.ref($0) == nil } ?? false }
            for (i, id) in missing.enumerated() {
                working = String(localized: "正在冲洗清晰版 \(i + 1)/\(missing.count)")
                _ = await model.largeDevelop(for: id)
            }
            if !missing.isEmpty { table.reopen(model.lightTableFrames) }
        }
        working = String(localized: "正在画观片台…")
        await Task.yield()
        let picture: CGImage?
        switch style {
        case "sheet": picture = table.exportLayout(longEdge: Double(longEdge), sharp: sharp, sheet: true)
        case "photos": picture = table.exportLayout(longEdge: Double(longEdge), sharp: sharp)
        case "poster": picture = table.exportPoster(longEdge: Double(longEdge), sharp: sharp)
        default: picture = table.exportPicture(longEdge: Double(longEdge), sharp: sharp)
        }
        guard let image = picture else {
            working = nil
            model.libraryMessage = String(localized: "观片台导出失败")
            return
        }
        let stamp = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Spektra Cam \(String(localized: "观片台")) \(stamp).jpg")
        try? FileManager.default.removeItem(at: url)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { working = nil; return }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { working = nil; return }
        working = nil
        dismiss()
        try? await Task.sleep(for: .milliseconds(400))      // the sheet gone before the share sheet comes
        ShareController.present(url: url) { try? FileManager.default.removeItem(at: url) }
    }
}
