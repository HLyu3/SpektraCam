//  RollLabel.swift — what is printed on a roll: round the cassette, and on the end of its box (the piece one puts in the
//  holder on the camera's back). The colours are the app's own for that film (`StockLook`), no maker's design.

import SwiftUI

struct RollLabel {
    let maker, name, speed: String
    let length: Int
    let shellColour, band, ink, base: CGColor

    init(_ stock: Stock, length: Int) {
        let look = StockLook.of(stock)
        let number = StockLook.speed(stock)
        maker = StockLook.maker(stock); speed = number
        name = stock.name.split(separator: " ").dropFirst().filter { $0 != number }.joined(separator: " ")
        self.length = length
        func c(_ v: Color) -> CGColor { UIColor(v).cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil) ?? grey(0.5) }
        shellColour = c(look.shell); band = c(look.band); ink = c(look.ink)
        // The back of the film, towards you when it is loaded: near black on colour film, greyer on silver, cooler on slides.
        base = stock.monochrome ? rgb(0.34, 0.345, 0.37) : stock.type == .positive ? rgb(0.24, 0.245, 0.27) : rgb(0.33, 0.28, 0.26)
    }

    private func fitted(_ s: String, _ size: CGFloat, _ width: CGFloat) -> CGFloat { min(size, width / CGFloat(max(s.count, 1)) / 0.86) }

    /// Round the cassette: 77 × 39.6 mm, printed twice so that it reads from either side.
    func shell() -> CGImage {
        let e = Engraving(77, 39.6, dots: 16, ground: shellColour)
        e.c.setFillColor(band); e.c.fill(CGRect(x: -38.5, y: -6.5, width: 77, height: 15))
        for x in [CGFloat(-15), 23.5] {
            e.text(maker, x, 13.4, fitted(maker, 3.4, 24), band)
            e.text(speed, x, 1.9, fitted(speed, 8.6, 20), ink)
            e.text(name.uppercased(), x, -4.2, fitted(name, 1.9, 24), ink)
            e.text("135 · \(length)", x, -11.4, 2.5, band)
        }
        // The DX squares: metal and lacquer.
        for k in 0..<6 { for row in 0..<2 where (k * 5 + row * 3 + speed.count) % 3 != 0 {
            e.c.setFillColor(row == 0 ? grey(0.78) : grey(0.05)); e.c.fill(CGRect(x: -2.6 + CGFloat(row) * 2.7, y: -18.6 + CGFloat(k) * 2, width: 2.4, height: 1.7))
        } }
        return e.image()
    }

    /// The box's end: 38 × 27 mm.
    func boxEnd() -> CGImage {
        let e = Engraving(38, 27, dots: 24, ground: shellColour)
        e.c.setFillColor(band); e.c.fill(CGRect(x: -19, y: -7.2, width: 38, height: 13.2))
        e.text(maker, 0, 9.7, fitted(maker, 3.6, 30), band)
        e.text(speed, 0, 0.6, fitted(speed, 7, 26), ink)
        e.text(name.uppercased(), 0, -5.1, fitted(name, 1.8, 32), ink)
        e.text("135 · \(length) EXP", 0, -10.4, 2.3, band)
        return e.image()
    }
}
