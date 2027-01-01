//  FilmCharacter.swift — a few words on what each film and paper does to a picture, for choosing among them. The stocks the
//  pickers list, no more; the held-back ones (更多胶片) show their kind.

import Foundation

extension Stock {
    /// Written from what this engine renders, not from the boxes: one chart through every film on its own paper (contrast,
    /// colourfulness, the tint of highlights and shadows, grain, the glow round a light), 2026-12-31. Velvia 50 comes out calmer
    /// than 100, the three Vision3 stocks nearly alike, CineStill 800T as 500T with the red glow.
    var character: String? {
        switch id {
        case "kodak_portra_160": String(localized: "柔和，颜色淡")
        case "kodak_portra_160nc": String(localized: "自然，颗粒细")
        case "kodak_portra_160vc": String(localized: "鲜艳，颗粒细")
        case "kodak_portra_400": String(localized: "柔和，人像百搭")
        case "kodak_portra_400nc": String(localized: "自然，不抢眼")
        case "kodak_portra_400vc": String(localized: "鲜艳，反差稍强")
        case "kodak_portra_800": String(localized: "柔和，有点颗粒")
        case "kodak_portra_800_push1": String(localized: "反差强，颜色浓")
        case "kodak_portra_800_push2": String(localized: "反差最强，最浓")
        case "kodak_ektar_100": String(localized: "干净，颗粒细")
        case "kodak_gold_200": String(localized: "高光偏暖，日常")
        case "kodak_ultramax_400": String(localized: "偏冷，黑得扎实")
        case "fujifilm_c200": String(localized: "鲜明，暗部偏冷")
        case "fujifilm_xtra_400": String(localized: "浓郁，反差很强")
        case "fujifilm_superia_reala": String(localized: "浓郁偏暖，细腻")
        case "fujifilm_pro_400h": String(localized: "清爽，暗部微绿")
        case "fujifilm_pro_160s": String(localized: "高光暖，暗部微绿")
        case "fujifilm_pro_160c": String(localized: "浓郁，高光偏暖")
        case "fujifilm_pro_800z": String(localized: "反差强，高光偏暖")
        case "kodak_vision3_50d": String(localized: "电影感，颗粒极细")
        case "kodak_vision3_250d": String(localized: "电影感，高光暖")
        case "kodak_vision3_200t": String(localized: "电影感，层次柔")
        case "kodak_vision3_500t": String(localized: "电影感，有点颗粒")
        case "kodak_vision2_500t": String(localized: "电影感，红色淡")
        case "kodak_verita_200d": String(localized: "电影感，反差低")
        case "cinestill_800t": String(localized: "灯光周围泛红晕")
        case "kodak_ektachrome_100": String(localized: "通透微暖，极细腻")
        case "kodak_kodachrome_25": String(localized: "颜色克制，细腻")
        case "kodak_kodachrome_64": String(localized: "复古，淡而偏暖")
        case "kodak_kodachrome_200": String(localized: "颜色最淡，老照片")
        case "fujifilm_provia_100f": String(localized: "中性，极细腻")
        case "fujifilm_astia_100f": String(localized: "反转片里最柔和")
        case "fujifilm_velvia_100": String(localized: "浓艳，适合风光")
        case "fujifilm_velvia_50": String(localized: "比 100 沉稳，偏暖")
        case "kodak_tmax_100": String(localized: "细腻，过渡平滑")
        case "kodak_tmax_400": String(localized: "灰调软，暗部透")
        case "kodak_tri_x_400": String(localized: "经典，颗粒明显")
        case "ilford_hp5_plus_400": String(localized: "反差稍强，有颗粒")
        case "ilford_delta_3200": String(localized: "颗粒最粗，反差强")
        case "fujifilm_neopan_acros_100_ii": String(localized: "干净，颗粒最细")
        case "fujifilm_neopan_400": String(localized: "颗粒粗，灰调多")
        // The papers, the same way: five films on each of them, 2027-01-01. They order alike on every film.
        case "kodak_portra_endura": String(localized: "柔和，颜色清淡")
        case "kodak_supra_endura": String(localized: "均衡，高光微暖")
        case "kodak_ultra_endura": String(localized: "反差强，高光冷")
        case "kodak_endura_premier": String(localized: "反差最强，最鲜艳")
        case "kodak_ektacolor_edge": String(localized: "白净，反差稍强")
        case "fujifilm_crystal_archive_typeii": String(localized: "自然，暗部微绿")
        case "kodak_2383": String(localized: "黑得深，高光暖")
        case "kodak_2393": String(localized: "黑最深，略暗")
        case "ilford_multigrade_iv_rc": String(localized: "用号数调反差")
        default: nil
        }
    }
}
