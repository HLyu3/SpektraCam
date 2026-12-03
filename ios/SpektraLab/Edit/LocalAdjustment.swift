//  LocalAdjustment.swift — one 局部调整 layer as saved in a recipe, and how its offsets add to the whole picture's.
//  The mask drawing, Vision masks and UI live in `LocalAdjust.swift`.

import Foundation

struct LocalAdjustment: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// subject / person: a mask Vision finds in the picture itself (`SubjectMasks`); 反向 turns it into the background.
    enum Kind: String, Codable, Sendable { case linear, radial, subject, person }

    var id = UUID()
    var kind: Kind = .linear
    /// Linear: full effect at (x0, y0), none at (x1, y1) — fractions of the picture's width and height.
    var x0 = 0.5, y0 = 0.15, x1 = 0.5, y1 = 0.55
    /// Radial: centre and radii (fractions of width / height), and the soft edge's share of the radius (0…1).
    var cx = 0.5, cy = 0.5, rx = 0.3, ry = 0.3, feather = 0.5
    /// The effect outside the shape instead of inside it.
    var inverted = false
    /// Offsets in `Adjustments`' own units.
    var exposure = 0.0, contrast = 0.0, highlights = 0.0, shadows = 0.0
    var temperature = 0.0, tint = 0.0, saturation = 0.0

    static let maxPerPhoto = 4

    var isNeutral: Bool {
        exposure == 0 && contrast == 0 && highlights == 0 && shadows == 0 && temperature == 0 && tint == 0 && saturation == 0
    }

    /// The sliders: key path, title, range, step.
    nonisolated(unsafe) static let controls: [(WritableKeyPath<LocalAdjustment, Double>, String, ClosedRange<Double>, Double)] = [
        (\.exposure, String(localized: "曝光"), -3...3, 0.05),
        (\.contrast, String(localized: "对比度"), -50...50, 1),
        (\.highlights, String(localized: "高光"), -100...100, 1),
        (\.shadows, String(localized: "阴影"), -100...100, 1),
        (\.temperature, String(localized: "色温"), -100...100, 1),
        (\.tint, String(localized: "色调"), -100...100, 1),
        (\.saturation, String(localized: "饱和度"), -100...100, 1),
    ]
}

extension Adjustments {
    /// The whole picture's look with a layer's offsets on top, each held to its control's range.
    func adding(_ l: LocalAdjustment) -> Adjustments {
        var a = self
        a.enabled = true
        a.exposure = min(max(a.exposure + l.exposure, -5), 5)
        a.contrast = min(max(a.contrast + l.contrast, -100), 100)
        a.highlights = min(max(a.highlights + l.highlights, -100), 100)
        a.shadows = min(max(a.shadows + l.shadows, -100), 100)
        a.temperature = min(max(a.temperature + l.temperature, -100), 100)
        a.tint = min(max(a.tint + l.tint, -100), 100)
        a.saturation = min(max(a.saturation + l.saturation, -100), 100)
        return a
    }
}
