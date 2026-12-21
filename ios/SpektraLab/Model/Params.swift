//  Params.swift — the develop parameters the app drives, and what each sends to the engine.
//
//  The engine takes its parameters as a JSON object (spk_engine.h). The keys below are the engine's own
//  (`spk_params_schema`): it refuses one it does not know, so renaming a case here changes behaviour.

import Foundation

/// A parameter's value as JSON holds it.
enum ParamValue: Codable, Equatable, Sendable {
    case number(Double)
    case bool(Bool)
    case string(String)

    init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        // Bool before Double: JSON's true must not come back as 1.
        if let b = try? single.decode(Bool.self) { self = .bool(b) }
        else if let d = try? single.decode(Double.self) { self = .number(d) }
        else if let s = try? single.decode(String.self) { self = .string(s) }
        else { throw DecodingError.dataCorruptedError(in: single, debugDescription: "expected a number, bool or string") }
    }

    func encode(to encoder: Encoder) throws {
        var single = encoder.singleValueContainer()
        switch self {
        case .number(let d): try single.encode(d)
        case .bool(let b): try single.encode(b)
        case .string(let s): try single.encode(s)
        }
    }

    /// A number, or a switch as 0 / 1.
    var doubleValue: Double? {
        switch self {
        case .number(let d): d
        case .bool(let b): b ? 1 : 0
        case .string: nil
        }
    }

    var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    var boolValue: Bool? { if case .bool(let b) = self { b } else { nil } }
}

/// The engine keys the app names in code. Aperture, shutter and ISO are not among them: in this engine they are
/// only the date back's text. Exposure is `exposure_compensation_ev` + `auto_exposure`; colour is the enlarger's
/// filter pack, not a camera white balance.
enum FilmParam: String, CaseIterable, Sendable {
    case filmStock = "film_stock"                       // a profile name: <resources>/profiles/<name>.json
    case printStock = "print_stock"
    case exposureCompensation = "exposure_compensation_ev"
    case autoExposure = "auto_exposure"
    case grainAmount = "grain_amount"
    case grainActive = "grain_active"
    /// 2.5.0: the grain's own blur in film µm (0 = the film's own grain).
    case grainSoftness = "grain_softness_um"
    case halationAmount = "halation_amount"
    case halationActive = "halation_active"
    case glareAmount = "glare_amount"
    case glareActive = "glare_active"
    case mFilterShift = "m_filter_shift"
    case yFilterShift = "y_filter_shift"
    case densityCurveGamma = "density_curve_gamma"
    /// UI only, stops brighter; goes out as `print_exposure = 2^-stops`.
    case printBrightness = "print_brightness_stops"
    case preflash = "preflash_exposure"
    case halationScatter = "halation_scatter_amount"
    case couplersAmount = "dir_couplers_amount"
    case sceneLatitudeActive = "scene_latitude_active"
    case highlightRoom = "scene_latitude_highlight_room"
    case shadowRoom = "scene_latitude_shadow_room"
    case scanFilm = "scan_film"
    case digitalIntermediate = "digital_intermediate"

    var key: String { rawValue }
}

/// The 调整 deck's groups.
enum ParamGroup: String, CaseIterable, Identifiable, Sendable {
    case exposure = "曝光", curve = "曲线", enlarger = "放大", placement = "置位", effects = "效果", output = "输出"
    var id: String { rawValue }
}

/// One slider or switch of the 调整 deck. Every value is a Double; a switch is 0 / 1.
struct ParamControl: Identifiable, Sendable {
    let key: String
    let title: String
    let range: ClosedRange<Double>
    let defaultValue: Double
    let group: ParamGroup
    let isToggle: Bool
    /// A line under a switch saying what it does.
    let note: String?

    var id: String { key }

    init(_ param: FilmParam, _ title: String, _ range: ClosedRange<Double> = 0...1, default value: Double = 0,
         in group: ParamGroup = .effects, toggle: Bool = false, note: String? = nil) {
        key = param.key
        self.title = title
        self.range = range
        defaultValue = value
        self.group = group
        isToggle = toggle
        self.note = note
    }

    /// The value as the engine takes it; nil for 印放亮度, which never goes out under its own key.
    func wire(_ value: Double) -> ParamValue? {
        guard key != FilmParam.printBrightness.key else { return nil }
        return isToggle ? .bool(value >= 0.5) : .number(value)
    }
}

/// The 调整 deck's controls, in the order it shows them.
enum ParamCatalog {
    static let all: [ParamControl] = [
        ParamControl(.exposureCompensation, String(localized: "曝光补偿"), -3...3, in: .exposure),

        ParamControl(.printBrightness, String(localized: "印放亮度"), -3...3, in: .enlarger),
        ParamControl(.yFilterShift, String(localized: "黄 ↔ 蓝"), -1...1, in: .enlarger),
        ParamControl(.mFilterShift, String(localized: "品红 ↔ 绿"), -1...1, in: .enlarger),
        ParamControl(.preflash, String(localized: "预闪"), 0...0.2, in: .enlarger),
        ParamControl(.densityCurveGamma, String(localized: "密度曲线"), 0.2...1.5, default: 1, in: .enlarger),

        ParamControl(.sceneLatitudeActive, String(localized: "场景置位"), in: .placement, toggle: true,
                     note: String(localized: "把超出相纸宽容度的高光和阴影柔和地收进来，像冲印师傅手工遮挡加光")),
        ParamControl(.highlightRoom, String(localized: "高光收回"), 0...6, in: .placement),
        ParamControl(.shadowRoom, String(localized: "阴影提起"), 0...6, in: .placement),

        ParamControl(.grainAmount, String(localized: "颗粒"), 0...2, default: 1),
        ParamControl(.grainSoftness, String(localized: "颗粒柔化"), 0...16,
                     note: String(localized: "颗粒本身的模糊（胶片上的微米），0 是这款胶片自己的颗粒")),
        ParamControl(.halationAmount, String(localized: "光晕"), 0...4, default: 1),
        ParamControl(.halationScatter, String(localized: "光晕扩散"), default: 1),
        ParamControl(.glareAmount, String(localized: "眩光"), 0...3, default: 1),
        ParamControl(.couplersAmount, String(localized: "成色剂"), 0...1.5, default: 1),

        ParamControl(.scanFilm, String(localized: "扫描底片"), in: .output, toggle: true,
                     note: String(localized: "不印放，直接看冲出来的底片（负片会是橙色的反相）")),
        ParamControl(.digitalIntermediate, String(localized: "数字中间片"), in: .output, toggle: true,
                     note: String(localized: "像电影后期那样把底片转成平淡的 Log 画面，留给后期调色")),
    ]

    private static let byKey = Dictionary(uniqueKeysWithValues: all.map { ($0.key, $0) })

    static func control(for key: String) -> ParamControl? { byKey[key] }
}

/// What a session opens with.
enum ParamDefaults {
    /// Read by `spk_open` only (not a schema row, so `spk_set_params` refuses it): the product defaults, which turn
    /// off the enlarger's mid-grey compensation so exposure compensation moves the print rather than being timed
    /// back out of it.
    static let productDefaultsKey = "product_defaults"

    static func delta(film: String, paper: String) -> [String: ParamValue] {
        var delta: [String: ParamValue] = [
            // The decoder hands over linear ProPhoto; the engine converts nothing it is not told to.
            "input_color_space": .string("ProPhoto RGB"),
            "input_cctf_decoding": .bool(false),
            // Display P3 like the phone's screen and the default export; sRGB looked flatter than the print.
            "output_color_space": .string("Display P3"),
            "output_cctf_encoding": .bool(true),
            FilmParam.filmStock.key: .string(film),
            FilmParam.printStock.key: .string(paper),
            FilmParam.autoExposure.key: .bool(true),
            "auto_exposure_method": .string("balanced"),
            "film_format_mm": .number(36),
            FilmParam.grainActive.key: .bool(true),
            "grain_sublayers_active": .bool(true),
            FilmParam.halationActive.key: .bool(true),
            "halation_headroom_ev": .number(4),
            "dir_couplers_active": .bool(true),
            FilmParam.glareActive.key: .bool(true),
            "filter_shift_scale": .number(40),
        ]
        for control in ParamCatalog.all {
            if let value = control.wire(control.defaultValue) { delta[control.key] = value }
        }
        return delta
    }
}
