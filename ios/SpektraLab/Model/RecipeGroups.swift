//  RecipeGroups.swift — 选择性复制 (2026-12-06), after upstream's `ClipboardGroup` (2.4.2's Copy Settings): a copied
//  look is pasted by parts. The clipboard keeps the whole recipe; the parts ticked (remembered) decide what a paste
//  writes. Film edge & date and watermarks are a frame's own more often than a roll's: unticked by default, as upstream.
//  Foundation only (CoreLogic tests).

import Foundation

enum RecipeGroup: String, CaseIterable, Codable, Sendable, Identifiable {
    case film, exposure, whiteBalance, curve, enlarger, effects, filmEdge, finish, watermark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .film: String(localized: "胶片与相纸")
        case .exposure: String(localized: "曝光与测光")
        case .whiteBalance: String(localized: "白平衡")
        case .curve: String(localized: "解码曲线")
        case .enlarger: String(localized: "放大机与置位")
        case .effects: String(localized: "效果（颗粒、光晕、漏光、镜头）")
        case .filmEdge: String(localized: "片边与日期")
        case .finish: String(localized: "后期（含局部、HDR）")
        case .watermark: String(localized: "水印")
        }
    }

    static let defaultSelection: Set<RecipeGroup> = Set(allCases).subtracting([.filmEdge, .watermark])

    static let rememberedKey = "SpektraLab.clipboardGroups"

    static func remembered(in defaults: UserDefaults = .standard) -> Set<RecipeGroup> {
        guard let raw = defaults.stringArray(forKey: rememberedKey) else { return defaultSelection }
        let kept = Set(raw.compactMap(RecipeGroup.init(rawValue:)))
        return kept.isEmpty ? defaultSelection : kept
    }

    static func remember(_ groups: Set<RecipeGroup>, in defaults: UserDefaults = .standard) {
        defaults.set(groups.map(\.rawValue).sorted(), forKey: rememberedKey)
    }

    /// The part a develop parameter belongs to (its deck group); unknown keys go with the effects.
    static func of(param key: String) -> RecipeGroup {
        switch ParamCatalog.control(for: key)?.group {
        case .exposure: .exposure
        case .enlarger, .placement: .enlarger
        case .output: .film
        default: .effects
        }
    }

    /// `target` with the `groups` of `source` written over it. Everything else stays the target's.
    static func merge(_ source: PhotoRecipe, onto target: PhotoRecipe, groups: Set<RecipeGroup>) -> PhotoRecipe {
        if groups == Set(allCases) { return source }
        var r = target
        for g in groups {
            switch g {
            case .film:
                r.filmStock = source.filmStock; r.printStock = source.printStock; r.paperGrade = source.paperGrade
                r.noFilm = source.noFilm; r.lensFilter = source.lensFilter; r.antihalationRemoved = source.antihalationRemoved
            case .exposure:
                r.exposureMethod = source.exposureMethod; r.autoPlacement = source.autoPlacement
            case .whiteBalance: r.sceneBalance = source.sceneBalance
            case .curve: r.sceneCurve = source.sceneCurve
            case .enlarger: break
            case .effects:
                r.leakKind = source.leakKind; r.leakAmount = source.leakAmount; r.leakEdge = source.leakEdge; r.leakSeed = source.leakSeed
                r.diffusionFamily = source.diffusionFamily; r.diffusionStrength = source.diffusionStrength
                r.lensCharacter = source.lensCharacter; r.lensAmount = source.lensAmount
            case .filmEdge:
                r.filmBorderEnabled = source.filmBorderEnabled; r.overscanFormat = source.overscanFormat
                r.stripOrientation = source.stripOrientation; r.filmFormatMM = source.filmFormatMM; r.edgeText = source.edgeText
                r.dateBackEnabled = source.dateBackEnabled; r.dateBackStyle = source.dateBackStyle
                r.dateBackPlacement = source.dateBackPlacement; r.dateBackCorner = source.dateBackCorner
            case .finish:
                r.adjustments = source.adjustments; r.localAdjustments = source.localAdjustments; r.hdr = source.hdr
            case .watermark: r.watermarks = source.watermarks
            }
        }
        // Parameters by their part: those of a ticked part come from the source (or go, back to the default).
        for key in Set(source.params.keys).union(target.params.keys) where groups.contains(of(param: key)) {
            r.params[key] = source.params[key]
        }
        return r
    }

    /// The parts that differ between two looks (编辑历史's line for a step), in the deck's order.
    static func changed(from a: PhotoRecipe, to b: PhotoRecipe) -> [RecipeGroup] {
        allCases.filter { merge(b, onto: a, groups: [$0]) != a }
    }
}
