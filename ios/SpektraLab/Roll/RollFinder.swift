//  RollFinder.swift — the film camera at the eye: the scene through its finder with the bright frame, the double image and
//  the meter's needle, and beside it what the fingers find without looking: the two rings on the left, the release with
//  the wind lever round it on the right. The same parts and the same state as the camera on the table (`RollStage`).

import MetalKit
import SwiftUI

/// Where things stand on the page with the camera at the eye.
@available(iOS 18.0, *)
struct FinderPlaces {
    let window, speed, stop: CGRect
    let hub: CGPoint
    static let arm: CGFloat = 80

    init(_ size: CGSize, _ edges: EdgeInsets) {
        let top: CGFloat = 16, foot: CGFloat = 62
        let left = edges.leading + 146, right = max(edges.trailing, 8) + 128
        let h = min(size.height - top - foot, (size.width - left - right) * 0.75), w = h * 4 / 3
        window = CGRect(x: left + (size.width - left - right - w) / 2, y: top + (size.height - top - foot - h) / 2, width: w, height: h)
        let drum = CGSize(width: 58, height: min(h * 0.66, 210)), middle = edges.leading + (window.minX - edges.leading) / 2 + 2, y = window.midY - drum.height / 2 + 8
        speed = CGRect(x: middle - 7 - drum.width, y: y, width: drum.width, height: drum.height)
        stop = CGRect(x: middle + 7, y: y, width: drum.width, height: drum.height)
        hub = CGPoint(x: min(window.maxX + 50, size.width - right + 48), y: window.minY + max(h * 0.36, 100))
    }

    func grip(at p: CGPoint) -> RollStage.Grip {
        if hypot(p.x - hub.x, p.y - hub.y) < 40 { return .button }
        if speed.insetBy(dx: -7, dy: -24).contains(p) { return .dial }
        if stop.insetBy(dx: -7, dy: -24).contains(p) { return .aperture }
        if window.contains(p) { return .focus }
        return p.x > window.maxX ? .lever : .around
    }
}

@available(iOS 18.0, *)
struct RollFinder: View {
    let stage: RollStage
    let size: CGSize
    let edges: EdgeInsets

    var body: some View {
        let places = FinderPlaces(size, edges), w = places.window
        ZStack(alignment: .topLeading) {
            Color.black
            // The camera's frames stand as the phone does, not as the page.
            FilmViewfinder(renderer: stage.finder, active: stage.raised, opaque: true)
                .frame(width: stage.turned ? w.height : w.width, height: stage.turned ? w.width : w.height)
                .rotationEffect(.degrees(stage.turned ? -90 : 0))
                .frame(width: w.width, height: w.height)
                .overlay {
                    // Down a tube: darker to its edge.
                    RoundedRectangle(cornerRadius: 26).strokeBorder(.black, lineWidth: 10).blur(radius: 9)
                    EllipticalGradient(colors: [.clear, .clear, .black.opacity(0.45)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.78)
                }
                .clipShape(RoundedRectangle(cornerRadius: 26))
                .position(x: w.midX, y: w.midY)
            if let problem = stage.problem { refused(problem).frame(width: w.width, height: w.height).position(x: w.midX, y: w.midY) }
            TimelineView(.animation(paused: !stage.raised)) { _ in
                let now = CACurrentMediaTime()          // held by the canvas: one that holds nothing new is not drawn again
                Canvas { g, _ in
                    _ = now
                    if stage.problem == nil { glass(&g, places) }
                    drum(&g, places.speed, RollCamera.shutters, at: Double(stage[.dial]) / 30, String(localized: "快门"))
                    drum(&g, places.stop, RollCamera.apertures, at: 3 - Double(stage[.aperture]) / 20, String(localized: "光圈"))
                    top(&g, places)
                }
            }
            .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }

    private func refused(_ problem: String) -> some View {
        Text(problem).font(.system(.footnote)).foregroundStyle(Color.labCream).multilineTextAlignment(.center).padding(24)
    }

    // MARK: in the glass

    private func glass(_ g: inout GraphicsContext, _ p: FinderPlaces) {
        let w = p.window, share = RollMeter.frame(phone: stage.phone)
        let f = CGRect(x: w.midX - w.width * share.width / 2, y: w.midY - w.height * share.height / 2, width: w.width * share.width, height: w.height * share.height)
        // The bright frame: its corners and a piece of every side.
        var line = Path()
        for (x, y) in [(CGFloat(-1), CGFloat(-1)), (1, -1), (1, 1), (-1, 1)] {
            let c = CGPoint(x: f.midX + x * f.width / 2, y: f.midY + y * f.height / 2), a = f.width * 0.13, b = f.height * 0.17
            line.move(to: CGPoint(x: c.x - x * a, y: c.y)); line.addLine(to: CGPoint(x: c.x - x * 5, y: c.y))
            line.addQuadCurve(to: CGPoint(x: c.x, y: c.y - y * 5), control: c); line.addLine(to: CGPoint(x: c.x, y: c.y - y * b))
        }
        for x in [f.minX, f.maxX] { line.move(to: CGPoint(x: x, y: f.midY - f.height * 0.09)); line.addLine(to: CGPoint(x: x, y: f.midY + f.height * 0.09)) }
        for y in [f.minY, f.maxY] { line.move(to: CGPoint(x: f.midX - f.width * 0.09, y: y)); line.addLine(to: CGPoint(x: f.midX + f.width * 0.09, y: y)) }
        g.drawLayer { l in
            l.addFilter(.shadow(color: .black.opacity(0.6), radius: 1.5))
            l.stroke(line, with: .color(Color(red: 1, green: 0.985, blue: 0.93).opacity(0.94)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        }
        // The meter: over at the top, under at the foot, right in the ring.
        let reach: CGFloat = min(w.height * 0.25, 78), x = f.maxX - 30, y = w.midY
        let slot = CGRect(x: x - 13, y: y - reach - 22, width: 26, height: 2 * reach + 44)
        g.fill(Path(roundedRect: slot, cornerRadius: 13), with: .color(.black.opacity(0.42)))
        for (sign, at) in [("+", slot.minY + 11), ("−", slot.maxY - 11)] { g.draw(Text(sign).font(.system(size: 14, weight: .bold)).foregroundStyle(Color.labCream), at: CGPoint(x: x, y: at)) }
        for k in -3...3 where k != 0 {
            g.fill(Path(CGRect(x: x - 3, y: y - CGFloat(k) * reach / 3 - 0.75, width: 6, height: 1.5)), with: .color(Color.labCream.opacity(0.6)))
        }
        g.stroke(Path(ellipseIn: CGRect(x: x - 6.5, y: y - 6.5, width: 13, height: 13)), with: .color(Color.labCream), lineWidth: 1.8)
        if stage.meter != nil {
            let n = y - CGFloat(stage[.needle]) * reach / 3
            g.fill(Path(roundedRect: CGRect(x: x - 11, y: n - 1.4, width: 22, height: 2.8), cornerRadius: 1.4), with: .color(Color.labRed))
        }
    }

    // MARK: under the fingers

    /// A ring seen from its side: the numbers go round it, the one that counts at the mark.
    private func drum(_ g: inout GraphicsContext, _ r: CGRect, _ marks: [String], at: Double, _ name: String) {
        let metal = Gradient(stops: [.init(color: Color(white: 0.02), location: 0), .init(color: Color(white: 0.15), location: 0.3), .init(color: Color(white: 0.21), location: 0.5), .init(color: Color(white: 0.13), location: 0.72), .init(color: Color(white: 0.02), location: 1)])
        g.fill(Path(roundedRect: r, cornerRadius: 9), with: .linearGradient(metal, startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY)))
        let radius = r.height / 2, step = 0.42
        // Its grooves, down both edges.
        for k in -40...40 {
            let a = Double(k) * step / 4 - (at - at.rounded(.down)) * step
            guard abs(a) < 1.45 else { continue }
            let y = r.midY + radius * sin(a), dark = 0.55 * cos(a)
            for x in [r.minX, r.maxX - 7] { g.fill(Path(CGRect(x: x, y: y, width: 7, height: max(1.6 * cos(a), 0.4))), with: .color(.black.opacity(dark))) }
        }
        for (k, mark) in marks.enumerated() {
            let a = (Double(k) - at) * step
            guard abs(a) < 1.35 else { continue }
            var l = g
            l.translateBy(x: r.midX, y: r.midY + radius * sin(a)); l.scaleBy(x: 1, y: cos(a))
            let here = max(1 - abs(Double(k) - at), 0)
            l.opacity = 0.25 + 0.75 * pow(cos(a), 2)
            l.draw(Text(mark).font(.custom("DINAlternate-Bold", fixedSize: 17 + 4 * here)).foregroundStyle(here > 0.5 ? Color.labRed : Color.labCream), at: .zero)
        }
        var tip = Path()
        tip.move(to: CGPoint(x: r.maxX + 1, y: r.midY)); tip.addLine(to: CGPoint(x: r.maxX + 6, y: r.midY - 4)); tip.addLine(to: CGPoint(x: r.maxX + 6, y: r.midY + 4)); tip.closeSubpath()
        g.fill(tip, with: .color(Color.labCream))
        g.draw(Text(name).font(.system(.caption2, weight: .medium)).foregroundStyle(Color.labDim), at: CGPoint(x: r.midX, y: r.maxY + 14))
    }

    /// The right end of the top plate, from above: the lever round the release, and the counter.
    private func top(_ g: inout GraphicsContext, _ p: FinderPlaces) {
        let c = p.hub
        func disc(_ r: CGFloat, _ light: Double, _ dark: Double) {
            g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                   with: .linearGradient(Gradient(colors: [Color(white: light), Color(white: dark)]), startPoint: CGPoint(x: c.x - r * 0.6, y: c.y - r), endPoint: CGPoint(x: c.x + r * 0.6, y: c.y + r)))
        }
        // How far there is to go, while it can be wound.
        if stage.step == .wind || stage.step == .blank(fire: false) {
            var way = Path(); way.addArc(center: c, radius: FinderPlaces.arm - 12, startAngle: .degrees(4), endAngle: .degrees(-106), clockwise: true)
            g.stroke(way, with: .color(Color.labCream.opacity(0.35)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [1, 7]))
        }
        var arm = g
        arm.translateBy(x: c.x, y: c.y); arm.rotate(by: .degrees(4 - Double(stage[.lever])))
        let lever = CGRect(x: 0, y: -9, width: FinderPlaces.arm, height: 18)
        arm.fill(Path(roundedRect: lever, cornerRadius: 9), with: .linearGradient(Gradient(colors: [Color(white: 0.92), Color(white: 0.55)]), startPoint: CGPoint(x: 0, y: -9), endPoint: CGPoint(x: 0, y: 9)))
        arm.fill(Path(roundedRect: CGRect(x: FinderPlaces.arm - 34, y: -11, width: 36, height: 22), cornerRadius: 10), with: .linearGradient(Gradient(colors: [Color(white: 0.26), Color(white: 0.1)]), startPoint: CGPoint(x: 0, y: -11), endPoint: CGPoint(x: 0, y: 11)))
        disc(37, 0.96, 0.5); disc(34, 0.62, 0.86)
        let down = CGFloat(min(max(stage[.button], 0), 1))
        disc(26 - 1.5 * down, 0.42 - 0.12 * down, 0.98 - 0.2 * down); disc(21 - 1.5 * down, 0.7 - 0.1 * down, 0.9 - 0.2 * down)
        // The counter, under its glass.
        let q = CGPoint(x: c.x, y: min(c.y + 104, p.window.maxY - 22)), dial = CGRect(x: q.x - 21, y: q.y - 21, width: 42, height: 42)
        g.fill(Path(ellipseIn: dial), with: .color(Color(white: 0.07)))
        g.stroke(Path(ellipseIn: dial), with: .linearGradient(Gradient(colors: [Color(white: 0.9), Color(white: 0.4)]), startPoint: CGPoint(x: 0, y: dial.minY), endPoint: CGPoint(x: 0, y: dial.maxY)), lineWidth: 2.5)
        g.draw(Text(stage.frame.map(String.init) ?? "S").font(.custom("DINAlternate-Bold", fixedSize: 19)).foregroundStyle(stage.frame == nil ? Color.labRed : Color.labCream), at: q)
    }
}
