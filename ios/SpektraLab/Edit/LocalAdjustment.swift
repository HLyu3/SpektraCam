//  LocalAdjustment.swift — one 局部调整 layer as saved in a recipe, and how its offsets add to the whole picture's.
//  The mask drawing, Vision masks and GPU blend live in `LocalAdjust.swift`, the panel and handles in `LocalPanel.swift`.
//
//  A layer's mask is up to `maxParts` parts joined in order (`mask`): the layer's own shape first (its fields stay flat
//  here, as photos saved before parts existed have them), then `parts`, each added to, taken from or intersected with
//  what the parts before it select — the product forms upstream uses: add m + c − mc, subtract m(1 − c), intersect mc.

import Foundation

struct LocalAdjustment: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// subject / person: a mask Vision finds in the picture itself (`SubjectMasks`); brush: strokes painted on the
    /// picture; luminance: the picture's own brightness between two levels.
    enum Kind: String, Codable, Sendable, CaseIterable { case linear, radial, subject, person, brush, luminance, sky }
    /// How a part joins what the parts before it select.
    enum Combine: String, Codable, Sendable, CaseIterable { case add, subtract, intersect }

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
    /// Brush: the strokes, in the order painted. Luminance: the range. (Optional: older photos have neither.)
    var strokes: [BrushStroke]? = nil
    var lumLow: Double? = nil, lumHigh: Double? = nil, lumSoft: Double? = nil
    /// The parts after the layer's own shape.
    var parts: [MaskPart]? = nil
    /// nil = 成片 (a 后期 layer over the print); "film" = 底片: only its exposure, on the scene before the film — dodging
    /// and burning in the camera (upstream 2.5.0's scene layers, `Edit/SceneLayers.swift`).
    var stage: String? = nil
    var onFilm: Bool { stage == "film" }

    static let maxPerPhoto = 4
    static let maxParts = 4

    var isNeutral: Bool {
        exposure == 0 && contrast == 0 && highlights == 0 && shadows == 0 && temperature == 0 && tint == 0 && saturation == 0
    }

    /// The layer's own shape as a part (always joined by adding, to nothing).
    var shape: MaskPart {
        get {
            var p = MaskPart(kind: kind)
            p.inverted = inverted
            p.x0 = x0; p.y0 = y0; p.x1 = x1; p.y1 = y1
            p.cx = cx; p.cy = cy; p.rx = rx; p.ry = ry; p.feather = feather
            p.strokes = strokes ?? []
            if let lumLow { p.lumLow = lumLow }
            if let lumHigh { p.lumHigh = lumHigh }
            if let lumSoft { p.lumSoft = lumSoft }
            return p
        }
        set {
            kind = newValue.kind; inverted = newValue.inverted
            x0 = newValue.x0; y0 = newValue.y0; x1 = newValue.x1; y1 = newValue.y1
            cx = newValue.cx; cy = newValue.cy; rx = newValue.rx; ry = newValue.ry; feather = newValue.feather
            strokes = newValue.kind == .brush ? newValue.strokes : nil
            let lum = newValue.kind == .luminance
            lumLow = lum ? newValue.lumLow : nil; lumHigh = lum ? newValue.lumHigh : nil; lumSoft = lum ? newValue.lumSoft : nil
        }
    }

    /// Every part in order, the layer's own shape first.
    var mask: [MaskPart] {
        get { [shape] + (parts ?? []) }
        set {
            guard let first = newValue.first else { return }
            shape = first
            parts = newValue.count > 1 ? Array(newValue.dropFirst()) : nil
        }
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

/// One part of a layer's mask.
struct MaskPart: Codable, Equatable, Hashable, Sendable {
    var kind: LocalAdjustment.Kind
    var combine: LocalAdjustment.Combine = .add
    var inverted = false
    var x0 = 0.5, y0 = 0.15, x1 = 0.5, y1 = 0.55
    var cx = 0.5, cy = 0.5, rx = 0.3, ry = 0.3, feather = 0.5
    var strokes: [BrushStroke] = []
    /// Luminance (0…1, the finished picture's encoded Rec. 709 luma): full between low and high, fading to none over
    /// `lumSoft` outside them. Defaults to the brights — a sky, mostly.
    var lumLow = 0.7, lumHigh = 1.0, lumSoft = 0.1

    init(kind: LocalAdjustment.Kind, combine: LocalAdjustment.Combine = .add) {
        self.kind = kind; self.combine = combine
    }

    /// Parts whose coverage is a texture the blend samples (found by Vision, or painted).
    var usesTexture: Bool { kind == .subject || kind == .person || kind == .brush || kind == .sky }

    /// Coverage of a part from the product forms, `m` what the parts before it select and `c` this part's own.
    static func join(_ m: Double, _ c: Double, _ combine: LocalAdjustment.Combine) -> Double {
        switch combine {
        case .add: m + c - m * c
        case .subtract: m * (1 - c)
        case .intersect: m * c
        }
    }
}

/// A brush stroke: dabs along `points` (x, y pairs in fractions of the picture's width and height).
struct BrushStroke: Codable, Equatable, Hashable, Sendable {
    var erase = false
    /// Radius in fractions of the picture's long edge.
    var radius = 0.03
    /// 0 = soft all the way from the centre, 1 = a hard edge.
    var hardness = 0.5
    /// How much one stroke lays down where it passes once (0…1); strokes over strokes build up.
    var flow = 1.0
    var points: [Double] = []

    /// The opacity of one dab, so that ~20 overlapping dabs (spaced a tenth of the radius) give `flow` (upstream's).
    var dabAlpha: Double { 1 - pow(1 - min(max(flow, 0), 0.999), 1.0 / 20) }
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
