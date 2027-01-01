//  EdgeWords.swift — what a film prints on its own edge: the words the engine is handed (`overscan_edge_text`). The tables are the
//  Mac app's (`FilmEdge/FilmEdgeStock.swift`, read off real strips), trimmed to the words and to which films have a print at all.

import Foundation

enum EdgeWords {
    /// The film's words on this gauge; nil: its edge print has not been measured, and the engine draws none.
    static func of(_ film: String, name: String, on120: Bool) -> String? {
        if let own = table[film] {
            let words = on120 ? own.k120 : own.k135
            return words.isEmpty ? nil : words
        }
        guard named.contains(film) else { return nil }
        return name.prefix { $0 != "(" }.trimmingCharacters(in: .whitespaces).uppercased()
    }

    /// Measured films that print their name.
    private static let named: Set = ["kodak_portra_160", "kodak_portra_400", "kodak_ektar_100", "cinestill_800t"]

    /// Films that print something other than their name, 135 and 120 apart; "": nothing is known of that gauge's print.
    /// On Fujifilm's layouts the first word is the maker's mark.
    private static let table: [String: (k135: String, k120: String)] = [
        "kodak_gold_200": ("KODAK GB 200-7", "KODAK 200"),
        "kodak_portra_800": ("KODAK PORTRA 800-3", "KODAK PORTRA 800"),
        "kodak_portra_800_push1": ("KODAK PORTRA 800-3", "KODAK PORTRA 800"),
        "kodak_portra_800_push2": ("KODAK PORTRA 800-3", "KODAK PORTRA 800"),
        "kodak_ultramax_400": ("KODAK GC 400", "KODAK GC 400"),
        "kodak_portra_160nc": ("KODAK 160NC", "KODAK 160NC-2"),
        "kodak_portra_160vc": ("KODAK 160VC", "KODAK 160VC-2"),
        "kodak_portra_400nc": ("KODAK 400NC", "KODAK 400NC-3"),
        "kodak_portra_400vc": ("KODAK 400VC", "KODAK 400VC-3"),
        "kodak_ektachrome_100": ("KODAK E100", "KODAK E100"),
        "fujifilm_c200": ("FUJI 200", "FUJI 200"),
        "fujifilm_xtra_400": ("S-400", "FUJI S-400"),
        "fujifilm_pro_400h": ("PRO400H", "FUJI PRO400H"),
        "fujifilm_provia_100f": ("FUJI RDPIII", "FUJI RDPIII"),
        "fujifilm_velvia_100": ("RVP100", "FUJI RVP100"),
        "kodak_vision3_50d": ("EASTMAN 5203", "EASTMAN 5203"),
        "kodak_vision3_250d": ("EASTMAN 5207", "EASTMAN 5207"),
        "kodak_vision3_200t": ("EASTMAN 5213", "EASTMAN 5213"),
        "kodak_vision3_500t": ("EASTMAN 5219", "EASTMAN 5219"),
        "kodak_tri_x_400": ("KODAK 400TX", "KODAK 400TX"),
        "kodak_tmax_100": ("KODAK 100TMX", "KODAK 100TMX"),
        "fujifilm_neopan_acros_100_ii": ("FUJI 100 ACROS II", "FUJI 100 ACROS II"),
        "ilford_hp5_plus_400": ("ILFORD HP5 PLUS", "ILFORD HP5 PLUS"),
        "ilford_fp4_plus_125": ("ILFORD FP4 PLUS", ""),
        "ilford_delta_400": ("", "ILFORD DELTA 400 PRO"),
        // From Fujifilm's data guide (AF3-207U), engine 2.5.1.
        "fujifilm_pro_160s": ("PRO 160S", "FUJI PRO160S"),
        "fujifilm_pro_160c": ("PRO 160C", "FUJI PRO160C"),
        "fujifilm_npl_160": ("", "FUJI NPL 160"),
        "fujifilm_pro_800z": ("800", "FUJI PRO 800Z"),
        "fujifilm_superia_reala": ("REALA", "FUJI REALA"),
        "fujifilm_superia_100": ("S-100", "FUJI S-100"),
        "fujifilm_superia_200": ("S-200", ""),
        "fujifilm_true_definition_400": ("TD400", ""),
        "fujifilm_superia_xtra_800": ("S-800", ""),
        "fujifilm_neopan_400": ("", "FUJI NP400PR"),
        "fujifilm_velvia_50": ("FUJI RVP", "FUJI RVP"),
        "fujifilm_velvia_100f": ("FUJI RVP100F", "FUJI RVP100F"),
        "fujifilm_astia_100f": ("FUJI RAP100F", "FUJI RAP100F"),
        "fujifilm_provia_400f": ("FUJI RHPIII", "FUJI RHPIII"),
        "fujifilm_64t_type_ii": ("FUJI RTPII", "FUJI RTPII"),
        "fujifilm_sensia_100": ("FUJI RA", ""),
        "fujifilm_sensia_200": ("FUJI RM", ""),
        "fujifilm_sensia_400": ("FUJI RH", ""),
    ]
}
