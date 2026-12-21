//  WatermarkPlacement.swift — where a 水印 sits on the picture, as saved in a recipe. Kept apart from the
//  drawing and the UI (`Watermark.swift`) so the recipe compiles without SwiftUI.

import CoreGraphics
import Foundation

struct WatermarkPlacement: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id = UUID()
    /// The mark's file (`WatermarkShelf`); one since deleted draws nothing.
    var mark: UUID
    /// The corner `dx`, `dy` are measured from: "br" · "bl" · "tr" · "tl" (`DateBackCorner`).
    var anchor = "br"
    /// The mark's centre in from `anchor`, and its width — fractions of the picture's short side.
    var dx = 0.2
    var dy = 0.1
    var size = 0.3
    /// Degrees, clockwise.
    var rotation = 0.0
    var opacity = 1.0
    /// nil = the PNG's own colours; "white" / "black" fills the mark's shape.
    var fill: String? = nil
    /// nil = 成片 (over the finished print); "film" = 底片: burnt into the scene before the film, so the film's grain,
    /// halation and colour develop it (upstream's 底片 stage, its white at +2.5 EV).
    var stage: String? = nil

    var onFilm: Bool { stage == "film" }

    var corner: DateBackCorner { DateBackCorner(rawValue: anchor) ?? .br }
    var isRight: Bool { corner == .br || corner == .tr }
    var isBottom: Bool { corner == .br || corner == .bl }

    /// The gap between the mark's edges and the picture's (short-side fractions), for a mark of `aspect` (w ÷ h).
    func margin(aspect: Double) -> Double { max(0, dx - size / 2) }

    /// Re-measured so its outer edges sit `margin` in from `anchor`'s two edges.
    func placed(margin: Double, aspect: Double) -> WatermarkPlacement {
        var p = self
        p.dx = margin + size / 2
        p.dy = margin + size / max(aspect, 0.01) / 2
        return p
    }

    /// Where it is drawn on a canvas of `canvas` (any unit, y down): centre, size before the turn.
    func frame(canvas: CGSize, aspect: Double) -> (center: CGPoint, size: CGSize) {
        let s = Double(min(canvas.width, canvas.height))
        let w = size * s, h = w / max(aspect, 0.01)
        let x = isRight ? Double(canvas.width) - dx * s : dx * s
        let y = isBottom ? Double(canvas.height) - dy * s : dy * s
        return (CGPoint(x: x, y: y), CGSize(width: w, height: h))
    }
}
