//  FilmTable.swift — the developed film: a strip of it as a picture (`FilmSheet`), the light box it is looked at on, and a
//  slide in its mount.

import SwiftUI

/// Developed film of one stock: its base, its perforations, the maker's edge print, the pictures.
@available(iOS 18.0, *)
struct FilmSheet: Sendable {
    let base: CGColor, ink: CGColor, name: String

    init(_ stock: Stock, _ process: FilmProcess) {
        name = stock.name.uppercased()
        switch process {
        case .c41: base = rgb(0.87, 0.525, 0.42); ink = rgb(0.42, 0.13, 0.06)               // the orange mask
        case .silver: base = rgb(0.80, 0.80, 0.815); ink = rgb(0.13, 0.13, 0.14)
        case .e6: base = rgb(0.035, 0.03, 0.035); ink = rgb(0.96, 0.62, 0.14)
        }
    }

    /// Its frames side by side, `of` places long: 38 × 35 mm each. `holes`: what is seen through the perforations.
    func strip(_ frames: [(CGImage?, Int)], holes: CGColor, of count: Int, dots: CGFloat = 10) -> CGImage? {
        let one = CGFloat(RollCamera.frameLength), w = one * CGFloat(count)
        let e = Engraving(w, 35, dots: dots, ground: base)
        e.c.interpolationQuality = .high
        Self.punch(e, holes)
        for (k, f) in frames.enumerated() {
            let x = (CGFloat(k) + 0.5) * one - w / 2
            if let p = f.0 { e.c.draw(p, in: CGRect(x: x - 18, y: -12, width: 36, height: 24)) }
            e.text("\(f.1)", x - 9, -16.6, 1.7, ink, font: "HelveticaNeue-Bold"); e.text("\(f.1)A", x + 10, -16.6, 1.5, ink, font: "HelveticaNeue-Medium")
            e.text(name, x, 16.6, min(1.6, 30 / CGFloat(max(name.count, 1)) / 0.62), ink, font: "HelveticaNeue-Medium")
        }
        return e.image()
    }

    private static func punch(_ e: Engraving, _ colour: CGColor) {
        e.c.setFillColor(colour)
        for k in 0..<Int(e.w / 4.75) { for y in [CGFloat(-14.35), 14.35] {
            e.c.addPath(CGPath(roundedRect: CGRect(x: 2.375 + CGFloat(k) * 4.75 - e.w / 2 - 0.99, y: y - 1.4, width: 1.98, height: 2.8), cornerWidth: 0.5, cornerHeight: 0.5, transform: nil)); e.c.fillPath()
        } }
    }

    /// The same strip in white, its perforations black: where there is film.
    static func solid(of count: Int, dots: CGFloat = 10) -> CGImage {
        let e = Engraving(CGFloat(RollCamera.frameLength) * CGFloat(count), 35, dots: dots, ground: grey(1))
        punch(e, grey(0))
        return e.image()
    }
}

/// The light box with the whole roll on it, in strips of six.
@available(iOS 18.0, *)
struct FilmTable: View {
    let stage: DarkroomStage, roll: FilmRoll, stock: Stock
    let size: CGSize, edges: EdgeInsets

    var body: some View {
        let rows = stride(from: 0, to: roll.shots.count, by: 6).map { Array(roll.shots[$0..<min($0 + 6, roll.shots.count)]) }
        let wide = size.width - edges.leading - edges.trailing - 150, high = size.height - edges.top - edges.bottom - 150
        let mm = min(wide / CGFloat(min(roll.shots.count, 6) * 38), rows.count == 1 ? min(high * 0.8 / 35, 6) : high / 1.6 / 35)
        ZStack {
            Color.black
            RoundedRectangle(cornerRadius: 14).fill(Self.light)
                .overlay { RoundedRectangle(cornerRadius: 14).stroke(Color(white: 0.16), lineWidth: 9) }
                .shadow(color: .white.opacity(0.16), radius: 46)
                .overlay {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 5 * mm) { ForEach(rows, id: \.first?.file) { row in strip(row, mm) } }
                            .padding(.vertical, 5 * mm)
                            .frame(maxWidth: .infinity, minHeight: size.height - edges.top - edges.bottom - 142)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .clipShape(RoundedRectangle(cornerRadius: 12)).padding(5)
                }
                .padding(edges).padding(EdgeInsets(top: 66, leading: 42, bottom: 70, trailing: 42))
        }
    }

    static let light = Color(red: 0.965, green: 0.97, blue: 0.985)

    private func strip(_ row: [RollShot], _ mm: CGFloat) -> some View {
        let ready = row.map { stage.negatives[$0.file]?.cgImage }
        return StripPicture(sheet: FilmSheet(stock, stage.process), frames: zip(ready, row.map(\.frame)).map { ($0, $1) })
            .overlay {
                HStack(spacing: 0) {
                    ForEach(row, id: \.file) { s in
                        Button { stage.choose(s) } label: {
                            ZStack {
                                if stage.negatives[s.file] == nil { ProgressView().tint(.black.opacity(0.5)) }
                                if s.printed != nil { PencilMark().stroke(Color(red: 0.80, green: 0.10, blue: 0.08).opacity(0.85), style: StrokeStyle(lineWidth: 0.9 * mm, lineCap: .round, lineJoin: .round)).frame(width: 13 * mm, height: 11 * mm).offset(x: 9 * mm, y: 5 * mm) }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(stage.negatives[s.file] == nil)
                        .accessibilityLabel(String(localized: "第 \(s.frame) 张"))
                        .accessibilityValue(s.printed == nil ? "" : String(localized: "已经印过"))
                    }
                }
            }
            .frame(width: CGFloat(row.count) * 38 * mm, height: 35 * mm)
            .shadow(color: .black.opacity(0.22), radius: 3, y: 2)
    }

    /// One strip, drawn off the main thread as its pictures arrive.
    private struct StripPicture: View {
        let sheet: FilmSheet, frames: [(CGImage?, Int)]
        @State private var picture: CGImage?

        var body: some View {
            ZStack {
                Color(cgColor: sheet.base)
                if let picture { Image(decorative: picture, scale: 1).resizable() }
            }
            .task(id: frames.filter { $0.0 != nil }.count) {
                let (sheet, frames) = (sheet, frames)
                picture = await Task.detached { sheet.strip(frames, holes: rgb(0.965, 0.97, 0.985), of: frames.count) }.value
            }
        }
    }

    /// A ring and a tick, as with a grease pencil.
    private struct PencilMark: Shape {
        func path(in r: CGRect) -> Path {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
            var p = Path()
            p.move(to: at(0.62, 0.02)); p.addCurve(to: at(0.10, 0.62), control1: at(0.20, -0.06), control2: at(-0.06, 0.30))
            p.addCurve(to: at(0.92, 0.66), control1: at(0.24, 1.08), control2: at(0.80, 1.06)); p.addCurve(to: at(0.50, 0.06), control1: at(1.08, 0.24), control2: at(0.82, -0.02))
            p.move(to: at(0.30, 0.50)); p.addLine(to: at(0.46, 0.70)); p.addLine(to: at(0.74, 0.28))
            return p
        }
    }
}

/// A slide in its mount, held against the light box.
struct SlideMount: View {
    let picture: UIImage?, number: Int, film: String

    var body: some View {
        let upright = (picture?.size.width ?? 3) < (picture?.size.height ?? 2)
        RoundedRectangle(cornerRadius: 9).fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.86)], startPoint: .top, endPoint: .bottom))
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { g in
                    let s = g.size.width / 50
                    ZStack {
                        Group {
                            if let picture { Image(uiImage: picture).resizable().scaledToFill() } else { Color(white: 0.75).overlay { ProgressView().tint(.black.opacity(0.5)) } }
                        }
                        .frame(width: (upright ? 23 : 35) * s, height: (upright ? 35 : 23) * s).clipShape(RoundedRectangle(cornerRadius: s))
                        .overlay { RoundedRectangle(cornerRadius: s).stroke(Color.black.opacity(0.35), lineWidth: 0.4 * s) }
                        Text(film).font(.custom("HelveticaNeue-Medium", fixedSize: 2 * s)).foregroundStyle(.black.opacity(0.6)).position(x: 25 * s, y: 4.2 * s)
                        Text(verbatim: "\(number)").font(.custom("HelveticaNeue-Bold", fixedSize: 2.6 * s)).foregroundStyle(.black.opacity(0.65)).position(x: 45 * s, y: 46 * s)
                    }
                    .frame(width: g.size.width, height: g.size.height)
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
            .accessibilityElement().accessibilityLabel(String(localized: "第 \(number) 张"))
    }
}
