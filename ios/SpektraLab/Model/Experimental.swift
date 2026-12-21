//  Experimental.swift — Settings › 通用 › 实验性功能 (off by default): the camera's 视频模式 and the 92 films engine 2.5.0
//  added (`StockCatalog.heldBack`). Unfinished or unchecked work the owner wants within reach but out of the way.

import Foundation

enum Experimental {
    static let key = "SpektraLab.experimental"
    static var on: Bool { UserDefaults.standard.bool(forKey: key) }
}
