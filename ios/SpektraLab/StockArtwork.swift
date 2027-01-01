//  StockArtwork.swift — a film as its 135 cassette with the leader out, a paper as a sheet in its envelope. Drawn in code so it is sharp at
//  every size (20 pt in the camera's handle, 50 pt in the pickers) and needs no image per stock. Colours: a family's
//  own where it is known (`StockLook.of`), otherwise a hue from the stock's id.

import SwiftUI

struct StockArtwork: View {
    let stock: Stock

    var body: some View {
        GeometryReader { box in
            if stock.support == .paper {
                PaperEnvelope(stock: stock, size: box.size)
            } else {
                Cassette(stock: stock, size: box.size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A stock's colours: the shell, its band and the band's lettering.
struct StockLook {
    let shell: Color
    let band: Color
    let ink: Color

    static func of(_ stock: Stock) -> StockLook {
        let id = stock.id.lowercased()
        if stock.monochrome { return StockLook(shell: Color(white: 0.16), band: Color(white: 0.93), ink: Color(white: 0.1)) }
        for (keys, look) in families where keys.contains(where: id.contains) { return look }
        // Anything else: a steady hue from the id, so the same stock always wears the same colour.
        let hue = Double(id.unicodeScalars.reduce(UInt32(7)) { ($0 &* 33) ^ $1.value } % 360) / 360
        return StockLook(shell: Color(hue: hue, saturation: 0.55, brightness: 0.55),
                    band: Color(hue: hue, saturation: 0.12, brightness: 0.96),
                    ink: Color(hue: hue, saturation: 0.7, brightness: 0.28))
    }

    /// The film's base: orange mask on a colour negative, grey on black and white, clear on a slide.
    static func base(_ stock: Stock) -> Color {
        if stock.monochrome { return Color(white: 0.22) }
        if stock.type == .positive { return Color(red: 0.42, green: 0.44, blue: 0.47) }
        return Color(red: 0.72, green: 0.38, blue: 0.16)
    }

    /// The maker, short: the first word of the name.
    static func maker(_ stock: Stock) -> String { stock.name.split(separator: " ").first.map { $0.uppercased() } ?? "FILM" }

    /// The film's speed: the first word of its name that starts with a number ("Vision3 500T" → 500T), else the first
    /// with one in it ("Ektachrome E100" → E100), else the process it takes.
    static func speed(_ stock: Stock) -> String {
        let words = stock.name.split(separator: " ")
        return (words.first { $0.first?.isNumber == true } ?? words.first { $0.contains(where: \.isNumber) }).map(String.init)
            ?? (stock.type == .positive ? "E-6" : "C-41")
    }

    private static let families: [([String], StockLook)] = [
        (["portra"], StockLook(shell: Color(red: 0.80, green: 0.47, blue: 0.24), band: Color(red: 0.99, green: 0.94, blue: 0.84),
                          ink: Color(red: 0.42, green: 0.16, blue: 0.08))),
        (["cinestill"], StockLook(shell: Color(red: 0.70, green: 0.10, blue: 0.12), band: Color(red: 0.12, green: 0.12, blue: 0.13),
                             ink: Color(red: 0.98, green: 0.86, blue: 0.70))),
        (["vision", "eastman", "2383", "2393"], StockLook(shell: Color(red: 0.14, green: 0.15, blue: 0.17),
                                                       band: Color(red: 0.95, green: 0.71, blue: 0.22), ink: Color(white: 0.1))),
        (["ektachrome", "kodachrome", "e100"], StockLook(shell: Color(red: 0.13, green: 0.22, blue: 0.46),
                                                     band: Color(red: 0.97, green: 0.80, blue: 0.27),
                                                     ink: Color(red: 0.10, green: 0.14, blue: 0.30))),
        (["kodak", "ektar", "gold", "ultramax", "colorplus"], StockLook(shell: Color(red: 0.95, green: 0.68, blue: 0.13),
                                                                    band: Color(red: 0.84, green: 0.18, blue: 0.12),
                                                                    ink: Color(red: 1, green: 0.93, blue: 0.70))),
        (["velvia"], StockLook(shell: Color(red: 0.18, green: 0.48, blue: 0.27), band: Color(red: 0.95, green: 0.95, blue: 0.88),
                          ink: Color(red: 0.62, green: 0.10, blue: 0.10))),
        (["provia", "astia"], StockLook(shell: Color(red: 0.15, green: 0.30, blue: 0.62), band: Color(red: 0.93, green: 0.94, blue: 0.90),
                                   ink: Color(red: 0.10, green: 0.20, blue: 0.42))),
        (["fuji", "superia", "pro400h", "c200"], StockLook(shell: Color(red: 0.13, green: 0.52, blue: 0.30),
                                                      band: Color(red: 0.97, green: 0.95, blue: 0.86),
                                                      ink: Color(red: 0.08, green: 0.30, blue: 0.16))),
    ]
}

/// A 135 cassette standing up, as one holds a roll: a printed metal shell between two rims, the spool's knob on
/// top, the black felt light trap down its right side, and the leader out of it — film base with a row of
/// perforations along each edge, cut to the half-width tongue every roll is sold with.
private struct Cassette: View {
    let stock: Stock
    let size: CGSize

    var body: some View {
        let look = StockLook.of(stock)
        Canvas { context, box in
            let w = box.width, h = box.height
            let bodyX = w * 0.05, bodyW = w * 0.5
            let bodyTop = h * 0.17, bodyBottom = h * 0.85
            let shellRect = CGRect(x: bodyX, y: bodyTop, width: bodyW, height: bodyBottom - bodyTop)

            // The leader first, so the shell's lip covers where it comes out.
            let lipX = bodyX + bodyW
            let filmH = (bodyBottom - bodyTop) * 0.78
            let filmTop = (bodyTop + bodyBottom) / 2 - filmH / 2, filmBottom = filmTop + filmH
            // The tongue: the upper half cut back along a curve, the lower half running on to the end.
            let end = w * 0.97, length = end - lipX
            let tongue = lipX + length * 0.3, cutEnd = lipX + length * 0.62
            var film = Path()
            film.move(to: CGPoint(x: lipX - 2, y: filmTop))
            film.addLine(to: CGPoint(x: tongue, y: filmTop))
            film.addQuadCurve(to: CGPoint(x: cutEnd, y: filmTop + filmH * 0.5),
                              control: CGPoint(x: cutEnd - length * 0.05, y: filmTop))
            film.addLine(to: CGPoint(x: end - length * 0.08, y: filmTop + filmH * 0.5))
            film.addQuadCurve(to: CGPoint(x: end, y: filmTop + filmH * 0.64), control: CGPoint(x: end, y: filmTop + filmH * 0.5))
            film.addLine(to: CGPoint(x: end, y: filmBottom))
            film.addLine(to: CGPoint(x: lipX - 2, y: filmBottom))
            film.closeSubpath()
            context.fill(film, with: .linearGradient(Gradient(colors: [StockLook.base(stock).opacity(0.95), StockLook.base(stock).opacity(0.8)]),
                                                     startPoint: CGPoint(x: lipX, y: filmTop), endPoint: CGPoint(x: end, y: filmBottom)))
            // Perforations: a row near each edge, the upper one stopping where the tongue begins.
            // 135's own proportions: holes 2.8 × 2 mm at a 4.75 mm pitch, 2 mm in from each edge of the 35 mm strip.
            let hole = CGSize(width: max(0.8, filmH * 0.08), height: max(0.8, filmH * 0.06)), pitch = filmH * 0.136
            for (y, stop) in [(filmTop + filmH * 0.05, tongue), (filmBottom - filmH * 0.05 - hole.height, end - length * 0.06)] {
                var x = lipX + pitch * 0.5
                while x + hole.width < stop {
                    context.fill(Path(roundedRect: CGRect(origin: CGPoint(x: x, y: y), size: hole), cornerRadius: hole.width * 0.3),
                                 with: .color(.black.opacity(0.55)))
                    x += pitch
                }
            }

            // The shell: the label printed round a cylinder — lit from the left, darker round the back.
            let shell = Path(roundedRect: shellRect, cornerRadius: bodyW * 0.06)
            context.fill(shell, with: .color(look.shell))
            context.drawLayer { band in
                band.clip(to: shell)
                let bandRect = CGRect(x: bodyX, y: bodyTop + (bodyBottom - bodyTop) * 0.22,
                                      width: bodyW, height: (bodyBottom - bodyTop) * 0.4)
                band.fill(Path(bandRect), with: .color(look.band))
                // The DX code: a strip of metal and black squares near the foot.
                let cell = bodyW / 9, dxY = bodyBottom - (bodyBottom - bodyTop) * 0.16
                for i in 0 ..< 9 where (stock.id.hashValue >> i) & 1 == 1 || i % 3 == 0 {
                    band.fill(Path(CGRect(x: bodyX + CGFloat(i) * cell, y: dxY, width: cell * 0.9, height: cell * 0.9)),
                              with: .color(.black.opacity(0.7)))
                }
                band.fill(shell, with: .linearGradient(
                    Gradient(stops: [.init(color: .white.opacity(0.18), location: 0), .init(color: .white.opacity(0.32), location: 0.22),
                                     .init(color: .clear, location: 0.45), .init(color: .black.opacity(0.42), location: 1)]),
                    startPoint: CGPoint(x: bodyX, y: 0), endPoint: CGPoint(x: bodyX + bodyW, y: 0)))
            }
            // The band's lettering, upright on the cylinder's face.
            let mid = CGPoint(x: bodyX + bodyW * 0.47, y: bodyTop + (bodyBottom - bodyTop) * 0.42)
            context.draw(Text(StockLook.maker(stock)).font(.system(size: bodyW * min(0.15, 0.95 / CGFloat(max(StockLook.maker(stock).count, 1))), weight: .bold)).foregroundStyle(look.ink.opacity(0.85)),
                         at: CGPoint(x: mid.x, y: mid.y - bodyW * 0.17))
            context.draw(Text(StockLook.speed(stock)).font(.system(size: bodyW * (StockLook.speed(stock).count > 3 ? 0.26 : 0.34), weight: .black, design: .rounded))
                            .foregroundStyle(look.ink),
                         at: CGPoint(x: mid.x, y: mid.y + bodyW * 0.1))
            // The light trap: black felt where the film leaves the shell.
            context.fill(Path(roundedRect: CGRect(x: lipX - bodyW * 0.1, y: filmTop - h * 0.02, width: bodyW * 0.14,
                                                  height: filmH + h * 0.04), cornerRadius: bodyW * 0.05),
                         with: .color(Color(white: 0.06)))

            // The rims, a little wider than the shell, and the spool's knob through the top one.
            let metal = Gradient(colors: [Color(white: 0.55), Color(white: 0.92), Color(white: 0.62), Color(white: 0.35)])
            let rimH = h * 0.065
            for y in [bodyTop - rimH * 0.8, bodyBottom - rimH * 0.2] {
                let rim = CGRect(x: bodyX - bodyW * 0.04, y: y, width: bodyW * 1.08, height: rimH)
                context.fill(Path(roundedRect: rim, cornerRadius: rimH * 0.45),
                             with: .linearGradient(metal, startPoint: CGPoint(x: rim.minX, y: 0), endPoint: CGPoint(x: rim.maxX, y: 0)))
            }
            let knob = CGRect(x: bodyX + bodyW * 0.36, y: bodyTop - rimH * 0.8 - h * 0.075, width: bodyW * 0.28, height: h * 0.085)
            context.fill(Path(roundedRect: knob, cornerRadius: knob.width * 0.18),
                         with: .linearGradient(metal, startPoint: CGPoint(x: knob.minX, y: 0), endPoint: CGPoint(x: knob.maxX, y: 0)))
        }
        .frame(width: max(size.width, 1), height: max(size.height, 1))
        .shadow(color: .black.opacity(0.35), radius: size.width * 0.025, y: size.width * 0.015)
    }
}

/// A paper: one sheet half out of its envelope, the maker on the flap.
private struct PaperEnvelope: View {
    let stock: Stock
    let size: CGSize

    var body: some View {
        let w = max(size.width, 1), h = max(size.height, 1)
        let tone = StockLook.of(stock).shell
        ZStack(alignment: .bottom) {
            // The sheet, a little warm, standing out of the envelope's top.
            RoundedRectangle(cornerRadius: w * 0.03)
                .fill(Color(red: 0.98, green: 0.97, blue: 0.94))
                .frame(width: w * 0.66, height: h * 0.7)
                .offset(x: w * 0.04, y: -h * 0.2)
            RoundedRectangle(cornerRadius: w * 0.06, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.2), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) { Rectangle().fill(tone).frame(height: h * 0.08) }
                .overlay {
                    Text(stock.monochrome ? "B&W" : maker)
                        .font(.system(size: w * 0.12, weight: .heavy))
                        .tracking(w * 0.008)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Color(white: 0.9))
                        .padding(.horizontal, w * 0.06)
                }
                .clipShape(RoundedRectangle(cornerRadius: w * 0.06, style: .continuous))
                .frame(width: w * 0.84, height: h * 0.52)
        }
        .frame(width: w, height: h * 0.92)
        .frame(width: w, height: h)
        .shadow(color: .black.opacity(0.3), radius: w * 0.03, y: w * 0.02)
    }

    private var maker: String { stock.name.split(separator: " ").first.map { $0.uppercased() } ?? "PAPER" }
}
