//  Watermark.swift — 水印: marks (PNG logos, or a line of text made into one) laid over the finished picture.
//  Trimmed from upstream's `Model/Watermark.swift` (2.4.1): the same placement — measured from the nearest corner
//  in fractions of the picture's SHORT side, so a corner logo sits the same on a portrait and a landscape frame —
//  and the same drawing order (first = bottom). 底片 marks (2026-12-20, upstream designed but
//  had not built it) are burnt into the decoded scene before the engine (`DecodedFrame.burned`), white at +2.5 EV.
//
//  The marks live in `<library>/watermarks/<uuid>.png`; a photo's placements are in its recipe (so paste and saved
//  recipes carry them) and never reach the engine.

import CoreGraphics
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum Watermark {
    static let maxPerPhoto = 4

    /// `image` with the marks drawn over it, at its own bit depth and colour space. Off the main actor.
    nonisolated static func composite(_ image: CGImage, _ marks: [(WatermarkPlacement, CGImage)]) -> CGImage {
        guard !marks.isEmpty else { return image }
        let w = image.width, h = image.height
        let deep = image.bitsPerComponent > 8
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.noneSkipLast.rawValue | (deep ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: deep ? 16 : 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: info) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // y down, as the placement measures.
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        for (p, mark) in marks {
            let aspect = Double(mark.width) / Double(max(mark.height, 1))
            let f = p.frame(canvas: CGSize(width: w, height: h), aspect: aspect)
            ctx.saveGState()
            ctx.setAlpha(CGFloat(min(max(p.opacity, 0), 1)))
            ctx.translateBy(x: f.center.x, y: f.center.y)
            ctx.rotate(by: CGFloat(p.rotation * .pi / 180))
            // The mark upright in y-down space: flip it back inside its own box.
            ctx.scaleBy(x: 1, y: -1)
            let box = CGRect(x: -f.size.width / 2, y: -f.size.height / 2, width: f.size.width, height: f.size.height)
            if let fill = p.fill {
                ctx.clip(to: box, mask: mark)
                ctx.setFillColor(fill == "black" ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1))
                ctx.fill(box)
            } else {
                ctx.draw(mark, in: box)
            }
            ctx.restoreGState()
        }
        return ctx.makeImage() ?? image
    }

    /// The 成片 marks (over the print) and the 底片 ones (burnt into the scene).
    nonisolated static func finished(_ marks: [(WatermarkPlacement, CGImage)]) -> [(WatermarkPlacement, CGImage)] { marks.filter { !$0.0.onFilm } }
    nonisolated static func film(_ marks: [(WatermarkPlacement, CGImage)]) -> [(WatermarkPlacement, CGImage)] { marks.filter { $0.0.onFilm } }

    /// A line of text as a white PNG on clear (the mark a phone user can make without a logo file).
    static func textMark(_ text: String) -> Data? {
        let font = UIFont.systemFont(ofSize: 160, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let size = (text as NSString).size(withAttributes: attrs)
        guard size.width > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: ceil(size.width) + 20, height: ceil(size.height) + 20), format: format)
            .image { _ in (text as NSString).draw(at: CGPoint(x: 10, y: 10), withAttributes: attrs) }
        return image.pngData()
    }
}

extension DecodedFrame {
    /// 底片: the marks blended into the scene-linear frame (in place, as `balanced`: the caller owns the decode), each
    /// drawn only over its own box. The mark's white lands at +2.5 EV over 18 % grey, as upstream's design has it.
    nonisolated func burned(_ marks: [(WatermarkPlacement, CGImage)]) -> DecodedFrame {
        guard !marks.isEmpty, width > 0, height > 0 else { return self }
        let (w, h) = (width, height)
        let white = Float(0.18 * pow(2, 2.5))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        pixels.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            let p = UnsafeMutablePointer(mutating: base)
            for (m, mark) in marks {
                let aspect = Double(mark.width) / Double(max(mark.height, 1))
                let f = m.frame(canvas: CGSize(width: w, height: h), aspect: aspect)
                let r = max(f.size.width, f.size.height) * 0.75   // covers the box at any turn (√2 / 2 ≈ 0.71)
                let x0 = max(0, Int(f.center.x - r)), x1 = min(w, Int(f.center.x + r) + 1)
                let y0 = max(0, Int(f.center.y - r)), y1 = min(h, Int(f.center.y + r) + 1)
                let bw = x1 - x0, bh = y1 - y0
                guard bw > 0, bh > 0,
                      let ctx = CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                      let data = ctx.data else { continue }
                ctx.interpolationQuality = .high
                // y down from the box's top-left, as the placement measures.
                ctx.translateBy(x: 0, y: CGFloat(bh)); ctx.scaleBy(x: 1, y: -1)
                ctx.setAlpha(CGFloat(min(max(m.opacity, 0), 1)))
                ctx.translateBy(x: f.center.x - CGFloat(x0), y: f.center.y - CGFloat(y0))
                ctx.rotate(by: CGFloat(m.rotation * .pi / 180))
                ctx.scaleBy(x: 1, y: -1)
                let box = CGRect(x: -f.size.width / 2, y: -f.size.height / 2, width: f.size.width, height: f.size.height)
                if let fill = m.fill {
                    ctx.clip(to: box, mask: mark)
                    ctx.setFillColor(fill == "black" ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1))
                    ctx.fill(box)
                } else {
                    ctx.draw(mark, in: box)
                }
                let q = data.assumingMemoryBound(to: UInt8.self)
                func lin(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
                for y in 0..<bh {
                    for x in 0..<bw {
                        let k = (y * bw + x) * 4
                        let a = Float(q[k + 3]) / 255
                        guard a > 0 else { continue }
                        let o = ((y0 + y) * w + x0 + x) * 3
                        for c in 0..<3 {
                            let v = lin(Float(q[k + c]) / 255 / a) * white
                            p[o + c] = p[o + c] * (1 - a) + v * a
                        }
                    }
                }
            }
        }
        return self
    }
}

/// The marks on disk, and their pictures cached.
@MainActor
final class WatermarkShelf: ObservableObject {
    @Published private(set) var marks: [UUID] = []
    private var cache: [UUID: CGImage] = [:]
    private let folder: URL

    init(root: URL) {
        folder = root.appendingPathComponent("watermarks", isDirectory: true)
        reload()
    }

    private func url(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".png") }

    private func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        marks = files.filter { $0.pathExtension == "png" }
            .sorted { ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
                    < ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
            .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }

    /// Any picture ImageIO reads, kept as PNG (its transparency with it), at most 2048 px.
    @discardableResult
    func add(_ data: Data) -> UUID? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID()
        guard let dest = CGImageDestinationCreateWithURL(url(id) as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        cache[id] = image
        reload()
        return id
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(id))
        cache[id] = nil
        reload()
    }

    func image(_ id: UUID) -> CGImage? {
        if let c = cache[id] { return c }
        guard let src = CGImageSourceCreateWithURL(url(id) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        cache[id] = image
        return image
    }

    func aspect(_ id: UUID) -> Double {
        guard let i = image(id) else { return 1 }
        return Double(i.width) / Double(max(i.height, 1))
    }

    /// A recipe's placements with their pictures, ready for `Watermark.composite`.
    func resolved(_ placements: [WatermarkPlacement]?) -> [(WatermarkPlacement, CGImage)] {
        (placements ?? []).compactMap { p in image(p.mark).map { (p, $0) } }
    }
}

// MARK: - the preview overlay

/// The marks over the canvas's picture (aspect-fit in `area`), as the export will draw them. With `edit` set (the 水印
/// tool open), each mark can be dragged, pinched and turned on the picture itself (upstream's on-canvas handles,
/// simplified): the new place is measured again from the nearest corner, as the panel's sliders measure it.
struct WatermarkOverlay: View {
    let placements: [WatermarkPlacement]
    let shelf: WatermarkShelf
    let picture: CGSize
    let area: CGSize
    var edit: ((WatermarkPlacement) -> Void)? = nil

    /// The placement a gesture started from (one mark at a time).
    @State private var start: WatermarkPlacement?
    @GestureState private var touching: UUID?

    var body: some View {
        let k = min(area.width / max(picture.width, 1), area.height / max(picture.height, 1))
        let shown = CGSize(width: picture.width * k, height: picture.height * k)
        let guide = guides(shown)
        ZStack(alignment: .topLeading) {
            // The picture's centre lines while the held mark sits on them (`moved` snaps it there).
            Path { path in
                if guide.v { path.move(to: CGPoint(x: shown.width / 2, y: 0)); path.addLine(to: CGPoint(x: shown.width / 2, y: shown.height)) }
                if guide.h { path.move(to: CGPoint(x: 0, y: shown.height / 2)); path.addLine(to: CGPoint(x: shown.width, y: shown.height / 2)) }
            }
            .stroke(Color.labRed, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            ForEach(placements) { p in
                if let mark = shelf.image(p.mark) {
                    let aspect = Double(mark.width) / Double(max(mark.height, 1))
                    let f = p.frame(canvas: shown, aspect: aspect)
                    Group {
                        if let fill = p.fill {
                            Rectangle().fill(fill == "black" ? Color.black : Color.white)
                                .mask(Image(decorative: mark, scale: 1).resizable())
                        } else {
                            Image(decorative: mark, scale: 1).resizable()
                        }
                    }
                    .opacity(p.opacity)
                    .frame(width: f.size.width, height: f.size.height)
                    .overlay {
                        if edit != nil {
                            Rectangle()
                                .strokeBorder(Color.labRed.opacity(touching == p.id ? 1 : 0.7),
                                              style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .padding(-6)
                        }
                    }
                    .contentShape(Rectangle().inset(by: -16))     // a small mark still takes a finger
                    .rotationEffect(.degrees(p.rotation))
                    .position(f.center)
                    .gesture(edit == nil ? nil : handles(p, canvas: shown))
                }
            }
        }
        .frame(width: shown.width, height: shown.height)
        .frame(width: area.width, height: area.height)
        .allowsHitTesting(edit != nil)
        .sensoryFeedback(.selection, trigger: guide.v || guide.h) { _, on in on }
    }

    /// Whether the mark being held is centred across (v) or down (h) the picture.
    private func guides(_ shown: CGSize) -> (v: Bool, h: Bool) {
        guard let id = touching, let p = placements.first(where: { $0.id == id }), let mark = shelf.image(p.mark) else { return (false, false) }
        let c = p.frame(canvas: shown, aspect: Double(mark.width) / Double(max(mark.height, 1))).center
        return (abs(c.x - shown.width / 2) < 0.5, abs(c.y - shown.height / 2) < 0.5)
    }

    /// Drag to move, pinch to size, two fingers to turn — together, like a photo in Photos' markup.
    private func handles(_ p: WatermarkPlacement, canvas: CGSize) -> some Gesture {
        let drag = DragGesture(minimumDistance: 0, coordinateSpace: .local)
        let pinch = MagnifyGesture()
        let turn = RotateGesture()
        return SimultaneousGesture(SimultaneousGesture(drag, pinch), turn)
            .updating($touching) { _, state, _ in state = p.id }
            .onChanged { value in
                let base = start ?? p
                if start == nil { start = p }
                let move = value.first?.first?.translation ?? .zero
                let scale = value.first?.second?.magnification ?? 1
                let angle = value.second?.rotation.degrees ?? 0
                edit?(Self.moved(base, by: move, scale: scale, turn: angle, canvas: canvas))
            }
            .onEnded { _ in start = nil }
    }

    /// `p` moved by `move` points, its size × `scale`, turned by `turn` degrees, measured from its new nearest corner.
    static func moved(_ p: WatermarkPlacement, by move: CGSize, scale: CGFloat, turn: Double, canvas: CGSize) -> WatermarkPlacement {
        let s = Double(min(canvas.width, canvas.height))
        guard s > 0 else { return p }
        let w = Double(canvas.width), h = Double(canvas.height)
        // The centre now, in points from the top-left, kept on the picture.
        var cx = (p.isRight ? w - p.dx * s : p.dx * s) + Double(move.width)
        var cy = (p.isBottom ? h - p.dy * s : p.dy * s) + Double(move.height)
        cx = min(max(cx, 0), w); cy = min(max(cy, 0), h)
        // Snaps to the picture's centre lines within 8 pt (shown as guides while held).
        if abs(cx - w / 2) < 8 { cx = w / 2 }
        if abs(cy - h / 2) < 8 { cy = h / 2 }
        var q = p
        let right = cx > w / 2, bottom = cy > h / 2
        q.anchor = (bottom ? "b" : "t") + (right ? "r" : "l")
        q.dx = (right ? w - cx : cx) / s
        q.dy = (bottom ? h - cy : cy) / s
        q.size = min(max(p.size * Double(scale), 0.03), 1)
        var r = (p.rotation + turn).truncatingRemainder(dividingBy: 360)
        if r > 180 { r -= 360 } else if r < -180 { r += 360 }
        q.rotation = abs(r) < 2 ? 0 : r          // snaps level near 0°
        return q
    }
}

// MARK: - the 水印 panel

struct WatermarkPanel: View {
    var model: ViewModel
    @ObservedObject var shelf: WatermarkShelf
    @State private var chosen: UUID?
    @State private var pickingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    @State private var pickingFile = false
    @State private var writing = false
    @State private var text = ""
    @State private var removing: UUID?

    private var placements: [WatermarkPlacement] { model.recipe.watermarks ?? [] }
    private var current: WatermarkPlacement? { placements.first { $0.id == chosen } ?? placements.last }

    var body: some View {
        ToolScroll {
            Text(String(localized: "水印库 · 点一下放到照片上，长按删除")).font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Menu {
                        Button { pickingPhoto = true } label: { Label(String(localized: "从相册（PNG 透明底最好）"), systemImage: "photo") }
                        Button { pickingFile = true } label: { Label(String(localized: "从文件"), systemImage: "folder") }
                        Button { text = ""; writing = true } label: { Label(String(localized: "用文字做一个"), systemImage: "textformat") }
                    } label: {
                        Image(systemName: "plus").font(.title3)
                            .frame(width: 56, height: 56)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .accessibilityLabel(String(localized: "添加水印"))
                    ForEach(shelf.marks, id: \.self) { id in
                        markTile(id)
                    }
                }
            }
            if let p = current {
                if placements.count > 1 {
                    Picker(String(localized: "水印"), selection: Binding(get: { p.id }, set: { chosen = $0 })) {
                        ForEach(Array(placements.enumerated()), id: \.element.id) { i, q in Text(String(localized: "水印 \(i + 1)")).tag(q.id) }
                    }
                    .pickerStyle(.segmented)
                }
                controls(p)
            } else {
                Note(String(localized: "还没有水印。点 ＋ 添加一个 PNG（透明底的签名或标志最好），或用文字做一个。导出的成片、缩略图和观片台都会带上。"))
            }
        }
        .photosPicker(isPresented: $pickingPhoto, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self), let id = shelf.add(data) { place(id) }
                photoItem = nil
            }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.png, .image]) { result in
            guard let url = try? result.get() else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), let id = shelf.add(data) { place(id) }
        }
        .alert(String(localized: "文字水印"), isPresented: $writing) {
            TextField(String(localized: "例如 © 你的名字"), text: $text)
            Button(String(localized: "取消"), role: .cancel) {}
            Button(String(localized: "做好")) { if let data = Watermark.textMark(text), let id = shelf.add(data) { place(id) } }
        }
        .confirmationDialog(String(localized: "从水印库删除这个水印？"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button(String(localized: "删除"), role: .destructive) { if let id = removing { shelf.delete(id) }; removing = nil }
        } message: { Text(String(localized: "已经放上去的照片不再显示它。")) }
    }

    private func markTile(_ id: UUID) -> some View {
        Button { place(id) } label: {
            Group {
                if let image = shelf.image(id) { Image(decorative: image, scale: 1).resizable().scaledToFit().padding(6) }
                else { Color.clear }
            }
            .frame(width: 56, height: 56)
            .background(Color(white: 0.35), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .contextMenu { Button(role: .destructive) { removing = id } label: { Label(String(localized: "从水印库删除"), systemImage: "trash") } }
    }

    private func place(_ id: UUID) {
        guard placements.count < Watermark.maxPerPhoto else { model.libraryMessage = String(localized: "一张照片最多 \(Watermark.maxPerPhoto) 个水印"); return }
        let p = WatermarkPlacement(mark: id, size: 0.25).placed(margin: 0.04, aspect: shelf.aspect(id))
        model.edit { r in r.watermarks = (r.watermarks ?? []) + [p] }
        chosen = p.id
    }

    private func update(_ p: WatermarkPlacement) {
        model.edit { r in
            var list = r.watermarks ?? []
            if let i = list.firstIndex(where: { $0.id == p.id }) { list[i] = p }
            r.watermarks = list
        }
    }

    @ViewBuilder private func controls(_ p: WatermarkPlacement) -> some View {
        let aspect = shelf.aspect(p.mark)
        let margin = p.margin(aspect: aspect)
        ChipRow(title: String(localized: "位置"), options: [("tl", String(localized: "左上")), ("tr", String(localized: "右上")), ("bl", String(localized: "左下")), ("br", String(localized: "右下"))],
                selected: p.anchor) { a in var q = p; q.anchor = a; update(q.placed(margin: margin, aspect: aspect)) }
        FinishSlider(title: String(localized: "大小"), value: Binding(get: { p.size }, set: { v in var q = p; q.size = v; update(q.placed(margin: margin, aspect: aspect)) }),
                     range: 0.03...1, rest: 0.25, text: { String(format: "%.0f%%", $0 * 100) })
        FinishSlider(title: String(localized: "边距"), value: Binding(get: { margin }, set: { update(p.placed(margin: $0, aspect: aspect)) }),
                     range: 0...0.3, rest: 0.04, text: { String(format: "%.0f%%", $0 * 100) })
        FinishSlider(title: String(localized: "透明度"), value: Binding(get: { p.opacity }, set: { v in var q = p; q.opacity = v; update(q) }),
                     range: 0.05...1, rest: 1, text: { String(format: "%.0f%%", $0 * 100) })
        FinishSlider(title: String(localized: "旋转"), value: Binding(get: { p.rotation }, set: { v in var q = p; q.rotation = v.rounded(); update(q) }),
                     range: -180...180, rest: 0, text: { String(format: "%.0f°", $0) })
        ChipRow(title: String(localized: "冲印"), options: [("", String(localized: "成片")), ("film", String(localized: "底片"))],
                selected: p.stage ?? "") { st in var q = p; q.stage = st.isEmpty ? nil : st; update(q) }
        if p.onFilm {
            Note(String(localized: "底片水印在胶片曝光前就印进画面，会带上这卷胶片的颗粒、光晕和颜色，像拍进去的一样。白色按比中灰亮 2.5 档曝光。"))
        }
        ChipRow(title: String(localized: "颜色"), options: [("", String(localized: "原样")), ("white", String(localized: "白色")), ("black", String(localized: "黑色"))], selected: p.fill ?? "") { f in
            var q = p; q.fill = f.isEmpty ? nil : f; update(q)
        }
        Button(role: .destructive) {
            model.edit { r in r.watermarks = (r.watermarks ?? []).filter { $0.id != p.id } }
            chosen = nil
        } label: { Label(String(localized: "从这张照片拿掉"), systemImage: "minus.circle").font(.footnote) }
    }
}
