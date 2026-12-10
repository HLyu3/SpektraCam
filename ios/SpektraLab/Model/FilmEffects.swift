//  FilmEffects.swift — the gates a picture can be laid into, and the camera back's date settings.
//
//  The film edge and the date are drawn by the engine on the negative itself (`overscan_*`, `date_back_*`), so they
//  take the same develop, grain and halation as the picture. These are only the choices the app offers.

import Foundation

/// A frame size on a strip of film: the engine's `overscan_format`.
struct FilmGate: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let detail: String
    let longEdgeMM: Double
    let shortEdgeMM: Double
    let supportsDateBack: Bool
    /// Across the strip, mm (the light table's film size).
    var filmWidthMM: Double = 35
    /// Cine gauges, the sprocket panorama and the half-frame pair: picked by hand, never by 自动.
    var manualOnly = false

    /// Long over short; the engine lays it either way round.
    var aspect: CGFloat { CGFloat(longEdgeMM / shortEdgeMM) }
    var isSquare: Bool { abs(longEdgeMM - shortEdgeMM) < 0.01 }
}

/// The way the strip runs. The frame sent to the engine is cut to this shape before developing, so crop, preview
/// and export agree; the engine then runs perforations and edge print along it.
enum FilmStripOrientation: String, CaseIterable, Identifiable, Sendable {
    case automatic, horizontal, vertical

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: String(localized: "自动")
        case .horizontal: String(localized: "横向")
        case .vertical: String(localized: "竖向")
        }
    }

    var detail: String {
        switch self {
        case .automatic: String(localized: "跟随照片")
        case .horizontal: String(localized: "横向片条")
        case .vertical: String(localized: "竖向片条")
        }
    }

    /// The width / height to cut the picture to: the gate's shape, turned to follow the photo under 自动.
    func targetAspect(for gate: FilmGate, sourceAspect: CGFloat) -> CGFloat {
        let upright = self == .vertical || (self == .automatic && sourceAspect < 1)
        return upright ? 1 / gate.aspect : gate.aspect
    }
}

enum FilmGateCatalog {
    static let automaticID = "auto"
    static let halfPairID = "135_half_pair"

    private static func gate(_ id: String, _ title: String, _ detail: String, _ long: Double, _ short: Double,
                             date: Bool = false, width: Double = 35, manual: Bool = false) -> FilmGate {
        FilmGate(id: id, title: title, detail: detail, longEdgeMM: long, shortEdgeMM: short, supportsDateBack: date,
                 filmWidthMM: width, manualOnly: manual)
    }

    /// The engine's gates (sizes from its `overscan.cpp`), as the pickers list them.
    static let gates: [FilmGate] = [
        gate("135", "35 mm", String(localized: "135 · 齿孔 / DX / 片边字"), 36.25, 24.3, date: true),
        gate("135_half", String(localized: "半格"), String(localized: "135 半格 · 竖构图"), 24, 18, date: true),
        gate("120_645", "120 / 645", String(localized: "6×4.5 · 片边字 / 日期"), 56, 41.5, date: true, width: 61),
        gate("120_6x6", "120 / 6×6", String(localized: "6×6 · 片边字 / 日期"), 56, 56, date: true, width: 61),
        gate("120_6x7", "120 / 6×7", String(localized: "6×7 · 片边字 / 日期"), 69.5, 56, date: true, width: 61),
        gate("120_6x8", "120 / 6×8", String(localized: "6×8 · 片边字 / 日期"), 76, 56, date: true, width: 61),
        gate("120_6x9", "120 / 6×9", String(localized: "6×9 · 片边字 / 日期"), 84, 56, date: true, width: 61),
        gate("135_xpan", "XPan", String(localized: "135 全景 · 无日期后背"), 65, 24),
        gate("120_6x12", "120 / 6×12", String(localized: "全景 · 无日期后背"), 112, 56, width: 61),
        gate("120_6x17", "120 / 6×17", String(localized: "全景 · 无日期后背"), 168, 56, width: 61),
        gate("135_sprocket", String(localized: "齿孔全景"), String(localized: "135 · 连齿孔一起曝光"), 72, 36, manual: true),
        gate("8_super", "Super 8", String(localized: "8 mm 电影 · 单边齿孔"), 5.79, 4.01, width: 7.976, manual: true),
        gate("16_super", "Super 16", String(localized: "16 mm 电影 · 单边齿孔"), 12.35, 7.50, width: 15.95, manual: true),
        gate("35_4perf", String(localized: "35 mm 电影"), String(localized: "4 齿孔 · 电影摄影机画幅"), 24.89, 18.67, manual: true),
        gate("65_5perf", String(localized: "65 mm 电影"), String(localized: "5 齿孔 · 宽银幕"), 52.63, 23.01, width: 64.97, manual: true),
        // Two 18 × 24 half frames on one 135 strip (engine: 135_half + `overscan_pair`), 37 × 24 so a crop keeps both.
        gate(halfPairID, String(localized: "半格双拼"), String(localized: "两张半格 · 135 片边"), 37, 24, manual: true),
        gate("65_15perf", "IMAX", String(localized: "65 mm · 15 齿孔 · 横向走片"), 70.41, 52.63, width: 64.97, manual: true),
    ]

    static func gate(id: String) -> FilmGate? { gates.first { $0.id == id } }

    /// The gate for a selection; 自动 picks by the photo's shape. Shape alone cannot tell 35 mm from a 120 frame of the
    /// same proportions, so only shapes that give themselves away are matched — square, the half-frame pair, a
    /// panorama — and everything else is 35 mm.
    static func resolve(selection: String, imageAspect: CGFloat?) -> FilmGate {
        if let chosen = gate(id: selection) { return chosen }
        let raw = imageAspect.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1.5
        let shape = Double(max(raw, 1 / raw))          // a portrait photo compared by long / short too
        func distance(_ g: FilmGate) -> Double { abs(log(shape / Double(g.aspect))) }

        let standard = gate(id: "135") ?? gates[0]
        for id in ["120_6x6", halfPairID] {            // the pair is 37:24, 3 % from 3:2: outside a 2 % match
            if let g = gate(id: id), distance(g) < 0.02 { return g }
        }
        if let panorama = gates.filter({ $0.aspect >= 1.9 && !$0.manualOnly }).min(by: { distance($0) < distance($1) }),
           distance(panorama) < 0.06 {
            return panorama
        }
        return standard
    }
}

enum DateBackStyle: String, CaseIterable, Identifiable, Sendable {
    case lcd
    case dots

    var id: String { rawValue }
    var title: String {
        switch self {
        case .lcd: String(localized: "液晶七段")
        case .dots: String(localized: "点阵")
        }
    }
}

enum DateBackPlacement: String, CaseIterable, Identifiable, Sendable {
    case frame
    case rebate

    var id: String { rawValue }
    var title: String {
        switch self {
        case .frame: String(localized: "画面内")
        case .rebate: String(localized: "片边之间")
        }
    }
}

enum DateBackCorner: String, CaseIterable, Identifiable, Sendable {
    case br, bl, tr, tl

    var id: String { rawValue }
    var title: String {
        switch self {
        case .br: String(localized: "右下")
        case .bl: String(localized: "左下")
        case .tr: String(localized: "右上")
        case .tl: String(localized: "左上")
        }
    }
}
