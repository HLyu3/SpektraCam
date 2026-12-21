//  StockCatalog.swift — the films and papers in the engine's bundle, read from their profiles.
//
//  Each stock is `<resources>/profiles/<id>.json`; its `info` block names it and says film or paper, negative or
//  slide, colour or silver. upstream's measured profiles and the product ones (black and white, CineStill, …) are
//  staged into the one folder by `ios/Tools/build-engine.sh`, as the engine looks a stock up there by id.

import Foundation
import Synchronization

/// One film or paper.
struct Stock: Identifiable, Hashable, Sendable {
    let id: String                  // the profile's file name, what the engine calls it
    let name: String                // "Kodak Portra 400"
    let support: Support
    let type: FilmType
    /// A silver emulsion (`channel_model` bw): black-and-white film or paper.
    var monochrome = false
    /// The paper the profile was measured for.
    var targetPrint: String? = nil

    enum Support: String, Sendable { case film, paper }
    /// A slide (positive) is the picture itself: scanned, never printed.
    enum FilmType: String, Sendable { case negative, positive }
}

/// Every stock the bundle carries, and the rules for pairing them.
struct StockCatalog: Sendable {
    let films: [Stock]              // negatives
    let papers: [Stock]
    let slides: [Stock]
    let grades: [PaperGrade]
    private let byID: [String: Stock]

    init(films: [Stock], papers: [Stock], slides: [Stock], grades: [PaperGrade]) {
        self.films = films
        self.papers = papers
        self.slides = slides
        self.grades = grades
        byID = Dictionary((films + papers + slides).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The profiles engine 2.5.0 added: in the pickers only with 实验性功能 on (the owner, 2026-12-20: too many that
    /// look alike). Still known by id either way, so a photo developed with one keeps its name and look.
    /// shortcut: a fixed list, drop it (or show a chosen few) when the picker has a way to tell films apart.
    /// What the pickers list: every stock with 实验性功能 on, else all but `heldBack`.
    static func shown(_ stocks: [Stock]) -> [Stock] {
        Experimental.on ? stocks : stocks.filter { !heldBack.contains($0.id) }
    }

    static let heldBack: Set<String> = [
        "fujifilm_200", "fujifilm_400", "fujifilm_64t_type_ii", "fujifilm_astia_100f", "fujifilm_eterna_250",
        "fujifilm_eterna_250d", "fujifilm_eterna_400", "fujifilm_eterna_500", "fujifilm_eterna_vivid_160",
        "fujifilm_f_64d", "fujifilm_neopan_1600", "fujifilm_neopan_400", "fujifilm_nexia_400",
        "fujifilm_nexia_800", "fujifilm_nexia_a200", "fujifilm_npl_160", "fujifilm_pro_160c",
        "fujifilm_pro_160s", "fujifilm_pro_800z", "fujifilm_provia_400f", "fujifilm_reala_500d",
        "fujifilm_sensia_100", "fujifilm_sensia_200", "fujifilm_sensia_400", "fujifilm_superia_100",
        "fujifilm_superia_1600", "fujifilm_superia_200", "fujifilm_superia_reala", "fujifilm_superia_xtra_800",
        "fujifilm_true_definition_400", "fujifilm_velvia_100f", "fujifilm_velvia_50", "ilford_delta_100",
        "ilford_delta_3200", "ilford_delta_400", "ilford_fp4_plus_125", "ilford_ortho_plus_80",
        "ilford_pan_f_plus_50", "ilford_sfx_200", "ilford_xp2_super_400", "kodak_double_x_5222",
        "kodak_ektachrome_100_plus", "kodak_ektachrome_100d_7294", "kodak_ektachrome_160t",
        "kodak_ektachrome_320t", "kodak_ektachrome_400x", "kodak_ektachrome_64", "kodak_ektachrome_64t",
        "kodak_ektachrome_e100_2", "kodak_ektachrome_e100g", "kodak_ektachrome_e100vs", "kodak_ektachrome_e200",
        "kodak_ektachrome_p1600", "kodak_ektapress_pj100", "kodak_ektapress_pj800", "kodak_elite_chrome_200",
        "kodak_elite_chrome_400", "kodak_elite_chrome_extra_color_100", "kodak_high_definition_200",
        "kodak_high_definition_400", "kodak_kodachrome_200", "kodak_kodachrome_25", "kodak_plus_x_125",
        "kodak_portra_100t", "kodak_pro_100", "kodak_pro_400mc", "kodak_pro_image_100", "kodak_profoto_100",
        "kodak_royal_gold_100", "kodak_royal_gold_200", "kodak_royal_gold_400", "kodak_royal_supra_200",
        "kodak_royal_supra_400", "kodak_supra_200", "kodak_supra_400", "kodak_tmax_400", "kodak_tmax_p3200",
        "kodak_ultra_color_100uc", "kodak_ultra_color_400uc", "kodak_vericolor_iii", "kodak_vision2_100t",
        "kodak_vision2_200t", "kodak_vision2_250d", "kodak_vision2_500t", "kodak_vision2_50d",
        "kodak_vision2_expression_500t", "kodak_vision_200t", "kodak_vision_250d", "kodak_vision_320t",
        "kodak_vision_500t", "kodak_vision_500t_5263", "kodak_vision_800t"

    ]

    /// Reads every profile; one unreadable file costs that stock, not the catalogue.
    static func load(resources: URL) -> StockCatalog {
        let folder = resources.appendingPathComponent("profiles")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let stocks = names.filter { $0.hasSuffix(".json") }.compactMap { file in
            stock(id: String(file.dropLast(5)), at: folder.appendingPathComponent(file))
        }
        // Colour first, then by name: the lists are read as menus.
        let sorted = stocks.sorted { ($0.monochrome ? 1 : 0, $0.name) < ($1.monochrome ? 1 : 0, $1.name) }
        return StockCatalog(films: sorted.filter { $0.support == .film && $0.type == .negative },
                            papers: sorted.filter { $0.support == .paper },
                            slides: sorted.filter { $0.support == .film && $0.type == .positive },
                            grades: PaperGrade.load(resources: resources))
    }

    private static func stock(id: String, at url: URL) -> Stock? {
        guard let data = try? Data(contentsOf: url),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let info = json["info"] as? [String: Any] else { return nil }
        // A profile derived from another may leave its info thin: it is then a negative film.
        let derived = json["derived_from"] != nil
        guard let support = Stock.Support(rawValue: info["support"] as? String ?? (derived ? "film" : "")),
              let type = Stock.FilmType(rawValue: info["type"] as? String ?? (derived ? "negative" : "")) else { return nil }
        return Stock(id: id, name: info["name"] as? String ?? id,
                     support: info["stage"] as? String == "printing" ? .paper : support,
                     type: type,
                     monochrome: info["channel_model"] as? String == "bw",
                     targetPrint: info["target_print"] as? String)
    }

    /// The bundle's catalogue, for code without a view model (a recipe's wire delta).
    static let shared = StockCatalog.load(resources: SpektraEngine.defaultResources())

    func stock(_ id: String) -> Stock? { byID[id] }
    func isMonochrome(_ id: String) -> Bool { byID[id]?.monochrome ?? false }
    func isSlide(_ id: String) -> Bool { byID[id]?.type == .positive }

    /// Silver prints on silver, colour on colour; an unknown stock rules nothing out (upstream's rule).
    func canPrint(film: String, on paper: String) -> Bool {
        guard let f = byID[film], let p = byID[paper] else { return true }
        return f.monochrome == p.monochrome
    }

    /// The paper the film's profile names, if it is a paper of the same kind, else the first paper of that kind.
    func ownPaper(of film: String) -> String? {
        guard let f = byID[film] else { return nil }
        if let own = f.targetPrint, let p = byID[own], p.support == .paper, p.monochrome == f.monochrome { return own }
        return papers.first { $0.monochrome == f.monochrome }?.id
    }

    func grade(_ name: String) -> PaperGrade? { grades.first { $0.name == name } }

    /// What opens when nothing is chosen.
    /// What 颗粒 1 is on each film, as the Mac app sends it (`grain_amount` = the slider × this, clamped to 0…2): the
    /// amount at which the engine renders the film's published granularity. Copied from upstream's
    /// `app/SpektraLab/Resources/StockCatalog.json` (8c8a880); a film missing here takes 1.
    static let ownGrain: [String: Double] = [
        "kodak_portra_400": 1.06, "kodak_gold_200": 0.97, "kodak_ektar_100": 0.79, "kodak_vision3_500t": 1.01,
        "cinestill_800t": 1.01, "fujifilm_pro_400h": 1.2, "kodak_portra_160": 0.92, "kodak_portra_800": 1.23,
        "kodak_portra_800_push1": 1.23, "kodak_portra_800_push2": 1.23, "kodak_portra_160nc": 0.79,
        "kodak_portra_160vc": 0.69, "kodak_portra_400nc": 0.94, "kodak_portra_400vc": 0.81, "kodak_ultramax_400": 1.09,
        "kodak_ultra_color_100uc": 0.75, "kodak_ultra_color_400uc": 1.16, "kodak_ektapress_pj100": 0.83,
        "kodak_ektapress_pj800": 0.98, "kodak_pro_100": 0.72, "kodak_pro_400mc": 1.2, "kodak_supra_200": 0.86,
        "kodak_supra_400": 1.07, "kodak_royal_supra_200": 0.86, "kodak_royal_supra_400": 1.2, "kodak_royal_gold_100":
        0.88, "kodak_royal_gold_200": 0.97, "kodak_royal_gold_400": 0.92, "kodak_portra_100t": 0.73,
        "kodak_profoto_100": 0.79, "kodak_vericolor_iii": 0.53, "kodak_high_definition_200": 0.86,
        "kodak_high_definition_400": 1.19, "kodak_pro_image_100": 0.79, "fujifilm_c200": 0.7, "fujifilm_xtra_400": 0.74,
        "fujifilm_pro_160s": 1.11, "fujifilm_pro_160c": 0.98, "fujifilm_npl_160": 0.86, "fujifilm_pro_800z": 0.96,
        "fujifilm_superia_reala": 0.47, "fujifilm_superia_100": 0.32, "fujifilm_superia_200": 0.55,
        "fujifilm_true_definition_400": 0.9, "fujifilm_superia_xtra_800": 0.93, "fujifilm_superia_1600": 1.21,
        "fujifilm_nexia_a200": 0.83, "fujifilm_nexia_400": 0.87, "fujifilm_nexia_800": 1.18, "fujifilm_200": 1.04,
        "fujifilm_400": 1.02, "kodak_ektachrome_100": 0.88, "kodak_kodachrome_64": 1.15, "kodak_ektachrome_64": 1.18,
        "kodak_ektachrome_64t": 1.14, "kodak_ektachrome_100_plus": 1.31, "kodak_ektachrome_e100vs": 0.8,
        "kodak_ektachrome_e100g": 0.8, "kodak_ektachrome_e200": 1.18, "kodak_ektachrome_160t": 1.24,
        "kodak_ektachrome_320t": 1.57, "kodak_ektachrome_400x": 1.98, "kodak_ektachrome_p1600": 2.0,
        "kodak_elite_chrome_extra_color_100": 0.8, "kodak_elite_chrome_200": 1.18, "kodak_elite_chrome_400": 1.95,
        "kodak_kodachrome_25": 0.61, "kodak_kodachrome_200": 1.92, "kodak_ektachrome_e100_2": 0.8,
        "kodak_ektachrome_100d_7294": 1.13, "fujifilm_provia_100f": 0.96, "fujifilm_velvia_100": 0.99,
        "fujifilm_velvia_50": 0.92, "fujifilm_velvia_100f": 0.79, "fujifilm_astia_100f": 0.56, "fujifilm_provia_400f":
        1.47, "fujifilm_64t_type_ii": 0.78, "fujifilm_sensia_100": 0.68, "fujifilm_sensia_200": 1.3,
        "fujifilm_sensia_400": 1.05, "kodak_vision3_50d": 0.69, "kodak_vision3_200t": 1.01, "kodak_vision3_250d": 0.83,
        "kodak_verita_200d": 1.06, "kodak_vision2_50d": 1.09, "kodak_vision2_100t": 0.91, "kodak_vision2_200t": 1.05,
        "kodak_vision2_250d": 1.15, "kodak_vision2_500t": 2.0, "kodak_vision2_expression_500t": 1.57,
        "kodak_vision_200t": 1.07, "kodak_vision_250d": 1.0, "kodak_vision_320t": 0.84, "kodak_vision_500t": 0.99,
        "kodak_vision_500t_5263": 1.24, "kodak_vision_800t": 0.93, "fujifilm_eterna_250": 1.34, "fujifilm_eterna_250d":
        1.15, "fujifilm_f_64d": 0.79, "fujifilm_reala_500d": 1.65, "fujifilm_eterna_vivid_160": 1.02,
        "fujifilm_eterna_400": 0.97, "fujifilm_eterna_500": 1.2, "kodak_tri_x_400": 1.7, "kodak_tmax_100": 0.74,
        "fujifilm_neopan_acros_100_ii": 0.64, "ilford_hp5_plus_400": 1.49, "ilford_pan_f_plus_50": 0.58,
        "ilford_fp4_plus_125": 1.41, "ilford_delta_100": 0.64, "ilford_delta_400": 1.24, "ilford_delta_3200": 2.0,
        "ilford_sfx_200": 1.31, "ilford_xp2_super_400": 1.63, "ilford_ortho_plus_80": 0.71, "kodak_tmax_400": 0.93,
        "kodak_tmax_p3200": 1.89, "kodak_plus_x_125": 0.98, "kodak_double_x_5222": 1.3, "fujifilm_neopan_400": 1.91,
        "fujifilm_neopan_1600": 2.0

    ]

    static let defaultFilm = "kodak_portra_400"
    /// A colour film's paper when nothing recommends one: Crystal Archive, what most labs print on.
    static let defaultPaper = "fujifilm_crystal_archive_typeii"
    /// The recommended paper last picked for a film in the camera (`ViewModel.paper(for:)`).
    static func filmPaperKey(_ film: String) -> String { "SpektraLab.filmPaper." + film }

    /// The papers a film is classically printed on, best first (shown as 推荐; the first is used when the film is
    /// chosen). The first is the Mac app's own pick (upstream `StockCatalog.ownPaper`, 2.5.0 line, checked
    /// 2026-12-21): Gold 200 and Ektar 100 on Supra Endura, UltraMax 400 on Ultra Endura, every other film on the paper
    /// its profile names (Portra on Portra Endura, cinema negatives — Fuji's Eterna too — on 2383). The rest are
    /// alternatives.
    static func recommendedPapers(for film: String) -> [String] {
        if film.hasPrefix("kodak_vision3") || film == "cinestill_800t" { return ["kodak_2383", "kodak_2393"] }
        if film == "kodak_portra_400" { return ["kodak_portra_endura", "kodak_supra_endura", "kodak_ultra_endura"] }
        if film.hasPrefix("kodak_portra") {
            return film.hasSuffix("vc") ? ["kodak_portra_endura", "kodak_ultra_endura", "kodak_supra_endura"]
                                        : ["kodak_portra_endura", "kodak_supra_endura"]
        }
        if film == "kodak_ektar_100" { return ["kodak_supra_endura", "kodak_ultra_endura"] }
        if film == "kodak_gold_200" { return ["kodak_supra_endura", "kodak_ektacolor_edge"] }
        if film == "kodak_ultramax_400" { return ["kodak_ultra_endura", "kodak_ektacolor_edge"] }
        if film.hasPrefix("fujifilm_") { return [shared.stock(film)?.targetPrint ?? defaultPaper] }
        return shared.stock(film)?.targetPrint.map { [$0] } ?? []
    }
}

/// A Multigrade filter: the enlarger pack and exposure for one contrast grade (`paper_grades.json`).
struct PaperGrade: Sendable, Hashable, Identifiable {
    let name: String
    let magenta: Double
    let yellow: Double
    let printExposure: Double
    var id: String { name }

    static let standard = "2"
    private static let order = ["00", "0", "1", "2", "3", "4", "5"]

    static func load(resources: URL) -> [PaperGrade] {
        guard let data = try? Data(contentsOf: resources.appendingPathComponent("paper_grades.json")),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let table = json["grades"] as? [String: [String: Double]] else { return [] }
        return table.compactMap { name, g in
            guard let m = g["m_filter_neutral"], let y = g["y_filter_neutral"], let e = g["print_exposure"] else { return nil }
            return PaperGrade(name: name, magenta: m, yellow: y, printExposure: e)
        }
        .sorted { (order.firstIndex(of: $0.name) ?? order.count) < (order.firstIndex(of: $1.name) ?? order.count) }
    }
}

// MARK: - brand, then name (upstream 2.4.1, `StockPreviewGrid`)
extension Stock {
    /// The maker, as the pickers' headers name it: the name's first word ("Kodak", "Fujifilm", "CineStill", "Ilford").
    var brand: String { name.split(separator: " ").first.map(String.init) ?? name }
    /// A motion-picture negative (Vision3, CineStill): its tile says 电影负片.
    var isCine: Bool { id.hasPrefix("kodak_vision3") || id.hasPrefix("cinestill") }

    /// By maker, then by name — case-blind, numbers by value (Portra 160 < 400 < 800 < 800 Push 1), as a reader
    /// files them.
    static func brandOrdered(_ stocks: [Stock]) -> [Stock] {
        let posix = Locale(identifier: "en_US_POSIX")
        func order(_ a: String, _ b: String) -> ComparisonResult {
            a.compare(b, options: [.caseInsensitive, .numeric], range: nil, locale: posix)
        }
        return stocks.sorted { a, b in
            let byBrand = order(a.brand, b.brand)
            return byBrand != .orderedSame ? byBrand == .orderedAscending : order(a.name, b.name) == .orderedAscending
        }
    }

    /// What kind of stock it is, as the pickers' headers name it (the default grouping since 2026-11-18; the owner
    /// found the makers' runs harder to choose from).
    var kind: String {
        if support == .paper {
            if monochrome { return String(localized: "黑白相纸") }
            return id.hasPrefix("kodak_23") ? String(localized: "电影正片") : String(localized: "彩色相纸")
        }
        if monochrome { return String(localized: "黑白负片") }
        if type == .positive { return String(localized: "反转片") }
        return isCine ? String(localized: "电影负片") : String(localized: "彩色负片")
    }

    private static let kinds = [String(localized: "彩色负片"), String(localized: "反转片"), String(localized: "电影负片"), String(localized: "黑白负片"), String(localized: "彩色相纸"), String(localized: "电影正片"), String(localized: "黑白相纸")]

    /// The pickers' order: by kind (default) or by maker, then by name. `SpektraLab.stockOrder` "kind" | "brand".
    static let orderKey = "SpektraLab.stockOrder"
    static var byKindOrder: Bool { (UserDefaults.standard.string(forKey: orderKey) ?? "kind") == "kind" }

    static func ordered(_ stocks: [Stock]) -> [Stock] {
        // The pickers ask on every redraw; sorting 130 names with a locale each time made them stutter.
        let byKind = byKindOrder
        let key = "\(byKind)|" + stocks.map(\.id).joined(separator: ",")
        if let hit = orderedCache.withLock({ $0[key] }) { return hit }
        let out = sortedForPickers(stocks, byKind: byKind)
        orderedCache.withLock { $0[key] = out }
        return out
    }

    private static let orderedCache = Mutex<[String: [Stock]]>([:])

    private static func sortedForPickers(_ stocks: [Stock], byKind: Bool) -> [Stock] {
        let named = brandOrdered(stocks)
        guard byKind else { return named }
        let rank = { (s: Stock) in kinds.firstIndex(of: s.kind) ?? kinds.count }
        return named.enumerated().sorted { a, b in
            rank(a.element) != rank(b.element) ? rank(a.element) < rank(b.element) : a.offset < b.offset
        }.map(\.element)
    }

    /// Ordered stocks in runs of one kind (or one maker), for the pickers' sections.
    static func grouped(_ stocks: [Stock]) -> [(String, [Stock])] {
        let byKind = byKindOrder
        var out: [(String, [Stock])] = []
        for s in ordered(stocks) {
            let key = byKind ? s.kind : s.brand
            if out.last?.0 == key { out[out.count - 1].1.append(s) } else { out.append((key, [s])) }
        }
        return out
    }

    /// Already brand-ordered stocks in runs of one maker, for the pickers' sections.
    static func byBrand(_ stocks: [Stock]) -> [(String, [Stock])] {
        var out: [(String, [Stock])] = []
        for s in stocks {
            if out.last?.0 == s.brand { out[out.count - 1].1.append(s) } else { out.append((s.brand, [s])) }
        }
        return out
    }
}
