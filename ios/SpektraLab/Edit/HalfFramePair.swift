//  HalfFramePair.swift — two photographs side by side on one piece of 135 film.
//
//  A trimmed take on upstream `Model/HalfFramePair.swift`: two 18 × 24 mm holes
//  side by side, 1 mm of unexposed base between them, each picture centred in
//  its hole and metered on its own. The piece is composed once, in the decoder's
//  linear ProPhoto, and kept as a 10-bit HEIF original, so the rest of the app
//  (film, paper, film edge, 后期, export) treats it as one photograph.
//  Turned pairs (2026-12-06): the piece stands, the holes 24 × 18 one above the other, the first on top (upstream's
//  rule). Each hole's colour (`PairColour`) is gains on its linear pixels before the piece is joined.
//  shortcut: a hole's colour is a pre-print gain, not its own enlarger pass (upstream prints each frame apart);
//  the film's response makes the two differ a little at strong settings.

import CoreGraphics
import CoreImage
import Foundation
import UniformTypeIdentifiers

struct PairSpec: Codable, Equatable, Sendable, Identifiable {
    var id: String { left.uuidString + right.uuidString }
    var left: UUID
    var right: UUID
    /// Stops on top of each picture's own meter.
    var leftEV = 0.0
    var rightEV = 0.0
    /// Which part of each picture fills its hole.
    var leftPlace = PairPlacement()
    var rightPlace = PairPlacement()
    /// 竖排: the piece turned, first ("left") on top. Nil = level (pairs made before 2026-12-06).
    var turned: Bool? = nil
    /// Each hole's own colour; nil = neutral.
    var leftColour: PairColour? = nil
    var rightColour: PairColour? = nil

    var isTurned: Bool { turned ?? false }

    var swapped: PairSpec {
        var s = self
        (s.left, s.right) = (right, left)
        (s.leftEV, s.rightEV) = (rightEV, leftEV)
        (s.leftPlace, s.rightPlace) = (rightPlace, leftPlace)
        (s.leftColour, s.rightColour) = (rightColour, leftColour)
        return s
    }
}

/// A hole's colour, as an enlarger's filtration would move it: warm (+ amber, − blue) and tint (+ magenta, − green),
/// −1…1 each, half a stop a channel at the ends, the luminance kept.
struct PairColour: Codable, Equatable, Sendable {
    var warm = 0.0
    var tint = 0.0

    var isNeutral: Bool { abs(warm) < 0.005 && abs(tint) < 0.005 }

    /// r, g, b gains (linear ProPhoto), ProPhoto luminance unchanged.
    var gains: (Float, Float, Float) {
        let r = pow(2, warm * 0.5), g = pow(2, -tint * 0.5), b = pow(2, -warm * 0.5)
        let y = 0.2880402 * r + 0.7118741 * g + 0.0000857 * b
        return (Float(r / y), Float(g / y), Float(b / y))
    }
}

/// A hole's window on its picture: centre (fractions of the upright picture) and zoom (1 = the
/// largest 18 × 24 window that fits).
struct PairPlacement: Codable, Equatable, Sendable {
    var cx = 0.5, cy = 0.5
    var zoom = 1.0
    static let maxZoom = 4.0
}

enum PairComposer {
    /// One hole, width over height (18 × 24 mm, the frame upright; 24 × 18 on a turned piece).
    static func holeAspect(turned: Bool) -> CGFloat { turned ? 24.0 / 18.0 : 18.0 / 24.0 }
    /// Unexposed base between the holes, as a fraction of the hole's height (1 mm of 24).
    static let gapFraction = 1.0 / 24.0
    /// The meter pulls each picture's log-average luminance to mid grey, within this many stops.
    static let meterRange = -3.0...3.0

    /// The window `place` cuts from a picture of `size` (upright), in fractions of it, kept inside it.
    static func window(_ place: PairPlacement, in size: CGSize, turned: Bool) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let aspect = holeAspect(turned: turned)
        let fitH = size.width / size.height > aspect ? size.height : size.width / aspect
        let z = min(max(place.zoom, 1), PairPlacement.maxZoom)
        let w = fitH * aspect / z / size.width, h = fitH / z / size.height
        let x = min(max(place.cx - w / 2, 0), 1 - w), y = min(max(place.cy - h / 2, 0), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// `place` with its centre pulled back inside the picture (what `window` would use).
    static func clamped(_ place: PairPlacement, in size: CGSize, turned: Bool) -> PairPlacement {
        let r = window(place, in: size, turned: turned)
        var p = place
        p.zoom = min(max(place.zoom, 1), PairPlacement.maxZoom)
        p.cx = r.midX; p.cy = r.midY
        return p
    }

    /// Stops that bring this picture's log-average luminance (linear ProPhoto Y) to 18 %.
    static func meter(_ frame: DecodedFrame) -> Double {
        let n = frame.width * frame.height
        guard n > 0 else { return 0 }
        let step = max(1, Int((Double(n) / 40_000).squareRoot()))
        var sum = 0.0, count = 0.0
        frame.pixels.withUnsafeBufferPointer { p in
            var y = 0
            while y < frame.height {
                var x = 0
                while x < frame.width {
                    let i = (y * frame.width + x) * 3
                    let lum = 0.2880402 * Double(p[i]) + 0.7118741 * Double(p[i + 1]) + 0.0000857 * Double(p[i + 2])
                    sum += log(max(lum, 1e-5)); count += 1
                    x += step
                }
                y += step
            }
        }
        let ev = log2(0.18) - sum / max(count, 1) / log(2)
        return min(max(ev, meterRange.lowerBound), meterRange.upperBound)
    }

    /// `frame` scaled (bilinear) to `height`, keeping its aspect. For a hole smaller than its neighbour:
    /// it gains no detail, but the larger picture keeps all of its own.
    static func scaled(_ frame: DecodedFrame, toHeight height: Int) -> DecodedFrame {
        guard frame.height != height else { return frame }
        return scaled(frame, by: Double(height) / Double(max(frame.height, 1)))
    }

    /// `frame` scaled to `width`, keeping its aspect (a turned piece's holes share their width).
    static func scaled(_ frame: DecodedFrame, toWidth width: Int) -> DecodedFrame {
        guard frame.width != width else { return frame }
        return scaled(frame, by: Double(width) / Double(max(frame.width, 1)))
    }

    private static func scaled(_ frame: DecodedFrame, by k: Double) -> DecodedFrame {
        guard frame.height > 1, frame.width > 1 else { return frame }
        let height = max(1, Int((Double(frame.height) * k).rounded()))
        let w = max(1, Int((Double(frame.width) * k).rounded())), sw = frame.width, sh = frame.height
        var out = [Float](repeating: 0, count: w * height * 3)
        frame.pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for y in 0..<height {
                    let fy = min(max((Double(y) + 0.5) / k - 0.5, 0), Double(sh - 1))
                    let y0 = Int(fy), y1 = min(y0 + 1, sh - 1), ty = Float(fy - Double(y0))
                    for x in 0..<w {
                        let fx = min(max((Double(x) + 0.5) / k - 0.5, 0), Double(sw - 1))
                        let x0 = Int(fx), x1 = min(x0 + 1, sw - 1), tx = Float(fx - Double(x0))
                        for c in 0..<3 {
                            let a = src[(y0 * sw + x0) * 3 + c], b = src[(y0 * sw + x1) * 3 + c]
                            let d = src[(y1 * sw + x0) * 3 + c], e = src[(y1 * sw + x1) * 3 + c]
                            let top = a + (b - a) * tx, bottom = d + (e - d) * tx
                            dst[(y * w + x) * 3 + c] = top + (bottom - top) * ty
                        }
                    }
                }
            }
        }
        return DecodedFrame(pixels: FloatRGBPixels(out), width: w, height: height)
    }

    /// The piece: `left` and `right` side by side with the gap (turned: `left` above `right`), each multiplied by
    /// its r, g, b gains. The larger hole sets the shared edge; the other is scaled up to it.
    static func compose(_ left: DecodedFrame, _ right: DecodedFrame, gains: [(Float, Float, Float)], turned: Bool = false) -> DecodedFrame {
        let across = turned ? max(left.width, right.width) : max(left.height, right.height)
        let a = turned ? scaled(left, toWidth: across) : scaled(left, toHeight: across)
        let b = turned ? scaled(right, toWidth: across) : scaled(right, toHeight: across)
        let gap = max(1, Int((Double(across) * gapFraction).rounded()))
        let w = turned ? across : a.width + gap + b.width
        let h = turned ? a.height + gap + b.height : across
        var out = [Float](repeating: 0, count: w * h * 3)
        let origins = turned ? [(0, 0), (0, a.height + gap)] : [(0, 0), (a.width + gap, 0)]
        out.withUnsafeMutableBufferPointer { dst in
            for (i, frame) in [a, b].enumerated() {
                let (x0, y0) = origins[i], g = gains[i]
                frame.pixels.withUnsafeBufferPointer { src in
                    for row in 0..<frame.height {
                        let from = row * frame.width * 3, to = ((row + y0) * w + x0) * 3
                        for x in 0..<frame.width {
                            dst[to + x * 3] = src[from + x * 3] * g.0
                            dst[to + x * 3 + 1] = src[from + x * 3 + 1] * g.1
                            dst[to + x * 3 + 2] = src[from + x * 3 + 2] * g.2
                        }
                    }
                }
            }
        }
        return DecodedFrame(pixels: FloatRGBPixels(out), width: w, height: h)
    }

    /// The piece as a 10-bit HEIF in ProPhoto, which `ImageDecoder` reads back into linear ProPhoto.
    static func heif(_ piece: DecodedFrame) throws -> Data {
        guard let linear = ImageDecoder.linearProPhoto,
              let proPhoto = CGColorSpace(name: CGColorSpace.rommrgb) else {
            throw DecodeError.unreadable("ProPhoto RGB is unavailable")
        }
        let n = piece.width * piece.height
        var rgba = [Float16](repeating: 1, count: n * 4)
        piece.pixels.withUnsafeBufferPointer { p in
            for i in 0..<n {
                rgba[i * 4] = Float16(p[i * 3]); rgba[i * 4 + 1] = Float16(p[i * 3 + 1]); rgba[i * 4 + 2] = Float16(p[i * 3 + 2])
            }
        }
        let data = rgba.withUnsafeBufferPointer { Data(buffer: $0) }
        let image = CIImage(bitmapData: data, bytesPerRow: piece.width * 8,
                            size: CGSize(width: piece.width, height: piece.height),
                            format: .RGBAh, colorSpace: linear)
        let context = CIContext(options: [.cacheIntermediates: false])
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        return try context.heif10Representation(of: image, colorSpace: proPhoto, options: [quality: 0.95])
    }
}

import SwiftUI

/// Choose the order and each picture's exposure, then compose the pair.
struct PairSheet: View {
    var model: ViewModel
    @State var spec: PairSpec
    /// The pair photo being made again (its file replaced, its look and crop kept); nil = a new photo.
    var replacing: UUID? = nil
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var working = false

    private func photo(_ id: UUID) -> LibraryPhoto? { model.library.first { $0.id == id } }

    /// A picture whose own hole would be far smaller than its neighbour's is scaled up and looks soft.
    private var lowResolutionNote: String? {
        guard let l = photo(spec.left), let r = photo(spec.right) else { return nil }
        let a = max(l.pixelWidth, l.pixelHeight), b = max(r.pixelWidth, r.pixelHeight)
        guard min(a, b) * 2 < max(a, b) else { return nil }
        let small = a < b ? l : r
        return String(localized: "「\(small.name)」只有 \(small.pixelWidth)×\(small.pixelHeight)，会被放大到另一张的尺寸，这一格会偏软。")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                preview
                    .padding(.top, 8)
                HStack(spacing: 16) {
                    Picker(String(localized: "排列"), selection: Binding(get: { spec.isTurned }, set: { spec.turned = $0 ? true : nil })) {
                        Text(String(localized: "横排")).tag(false)
                        Text(String(localized: "竖排")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 160)
                    Button {
                        spec = spec.swapped
                    } label: {
                        Label(String(localized: "互换"), systemImage: spec.isTurned ? "arrow.up.arrow.down" : "arrow.left.arrow.right")
                            .font(.footnote.weight(.semibold))
                    }
                }
                ScrollView {
                VStack(spacing: 10) {
                    FinishSlider(title: spec.isTurned ? String(localized: "上格曝光") : String(localized: "左格曝光"), value: $spec.leftEV, range: -2...2,
                                 text: { String(format: "%+.1f EV", $0) })
                    FinishSlider(title: spec.isTurned ? String(localized: "下格曝光") : String(localized: "右格曝光"), value: $spec.rightEV, range: -2...2,
                                 text: { String(format: "%+.1f EV", $0) })
                    DisclosureGroup(String(localized: "每格色彩")) {
                        colourSliders(spec.isTurned ? String(localized: "上格") : String(localized: "左格"), $spec.leftColour)
                        colourSliders(spec.isTurned ? String(localized: "下格") : String(localized: "右格"), $spec.rightColour)
                    }
                    .font(.footnote)
                    if let small = lowResolutionNote {
                        Text(small)
                            .font(.caption2)
                            .foregroundStyle(Color.labRed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text(String(localized: "两格各自测光，先拉到中灰，这里再各自加减。双击标题归零。"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                }
                Button {
                    working = true
                    Task {
                        let made = await model.makePair(spec, replacing: replacing)
                        working = false
                        if made != nil { done(); dismiss() }
                    }
                } label: {
                    HStack {
                        if working { ProgressView().tint(.white) }
                        Text(working ? String(localized: "正在合成…") : replacing == nil ? String(localized: "生成双拼") : String(localized: "更新双拼"))
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.labRed, in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(working)
            }
            .padding(20)
            .background(Color.labInk.ignoresSafeArea())
            .navigationTitle(String(localized: "半格双拼"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "取消")) { dismiss() }.disabled(working) }
            }
            .interactiveDismissDisabled(working)
        }
        .tint(Color.labRed)
        .labSheetBackground()
    }

    /// A hole's 冷暖 and 品绿, nil kept for neutral.
    private func colourSliders(_ hole: String, _ colour: Binding<PairColour?>) -> some View {
        func part(_ key: WritableKeyPath<PairColour, Double>) -> Binding<Double> {
            Binding(get: { colour.wrappedValue?[keyPath: key] ?? 0 },
                    set: { v in var c = colour.wrappedValue ?? PairColour(); c[keyPath: key] = v; colour.wrappedValue = c.isNeutral ? nil : c })
        }
        return VStack(spacing: 6) {
            FinishSlider(title: String(localized: "\(hole) · 冷暖"), value: part(\.warm), range: -1...1, text: { String(format: "%+.0f", $0 * 100) })
            FinishSlider(title: String(localized: "\(hole) · 品绿"), value: part(\.tint), range: -1...1, text: { String(format: "%+.0f", $0 * 100) })
        }
        .padding(.top, 6)
    }

    /// The two holes from the wall thumbnails, each brightened by its meter and its stops.
    private var preview: some View {
        let holes = Group {
            if let l = photo(spec.left) { PairHoleView(photo: l, place: $spec.leftPlace, ev: spec.leftEV, colour: spec.leftColour, turned: spec.isTurned) }
            if let r = photo(spec.right) { PairHoleView(photo: r, place: $spec.rightPlace, ev: spec.rightEV, colour: spec.rightColour, turned: spec.isTurned) }
        }
        return VStack(spacing: 6) {
            Group {
                if spec.isTurned { VStack(spacing: 4) { holes }.frame(maxHeight: 300) }
                else { HStack(spacing: 4) { holes }.frame(maxWidth: 340) }
            }
            .padding(4)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(String(localized: "拖动选取画面，双指缩放取局部，双击恢复整幅"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

/// One hole: the picture under it, moved with a finger and zoomed with two.
struct PairHoleView: View {
    let photo: LibraryPhoto
    @Binding var place: PairPlacement
    let ev: Double
    var colour: PairColour? = nil
    var turned = false
    @State private var start: PairPlacement?

    var body: some View {
        GeometryReader { geo in
            let image = photo.thumbnail.size
            let r = PairComposer.window(place, in: image, turned: turned)
            let shown = CGSize(width: geo.size.width / r.width, height: geo.size.height / r.height)
            Image(uiImage: photo.thumbnail)
                .resizable()
                .frame(width: shown.width, height: shown.height)
                .offset(x: -r.minX * shown.width, y: -r.minY * shown.height)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .clipped()
                // A rough stand-in for the stops; the real meter runs on the full pictures.
                .overlay(Color.white.opacity(max(0, ev) * 0.12))
                .overlay(Color.black.opacity(max(0, -ev) * 0.2))
                // The hole's colour, roughly: an amber/blue and magenta/green wash.
                .overlay((colour?.warm ?? 0) >= 0 ? Color.orange.opacity((colour?.warm ?? 0) * 0.25) : Color.blue.opacity(-(colour?.warm ?? 0) * 0.25))
                .overlay((colour?.tint ?? 0) >= 0 ? Color.pink.opacity((colour?.tint ?? 0) * 0.2) : Color.green.opacity(-(colour?.tint ?? 0) * 0.2))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { g in
                            let s = start ?? place
                            start = s
                            var p = s
                            p.cx -= g.translation.width / shown.width
                            p.cy -= g.translation.height / shown.height
                            place = PairComposer.clamped(p, in: image, turned: turned)
                        }
                        .onEnded { _ in start = nil }
                        .simultaneously(with: MagnifyGesture()
                            .onChanged { g in
                                let s = start ?? place
                                start = s
                                var p = s
                                p.zoom = s.zoom * g.magnification
                                place = PairComposer.clamped(p, in: image, turned: turned)
                            }
                            .onEnded { _ in start = nil })
                )
                .onTapGesture(count: 2) { place = PairPlacement() }
        }
        .aspectRatio(PairComposer.holeAspect(turned: turned), contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
