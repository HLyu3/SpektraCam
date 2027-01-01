//  Experimental.swift — Settings › 通用 › 实验性功能, two switches, both off by default: the camera's 视频模式, and the 80 lesser-known
//  films of engine 2.5.0 (`StockCatalog.heldBack`). Unfinished or unchecked work the owner wants within reach but out of the way.

import Foundation

enum Experimental {
    /// One switch for both until 2026-12-30: what each of the two starts from.
    private static let both = "SpektraLab.experimental"
    static let videoKey = "SpektraLab.experimentalVideo", filmsKey = "SpektraLab.experimentalFilms"
    static var video: Bool { on(videoKey) }
    static var films: Bool { on(filmsKey) }
    private static func on(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? UserDefaults.standard.bool(forKey: both)
    }
}
