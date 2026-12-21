//  Repair.swift — 修复 (upstream 2.5.0's Repair, the dust-spot half): a tap on a speck heals it from a nearby patch of the
//  same photograph, in the scene-linear frame BEFORE the film (`RepairPass`, copied from upstream), so grain and
//  halation develop over the healed pixels. Spots are stored in the photograph's own normalised coordinates (S: the
//  whole decode, before crop / straighten / turns), radius in units of its long edge — so a crop changed later keeps
//  them on their specks, and every decode size heals the same places.
//  Not ported: 自动查找 (`RepairDetect`), scratches / hairs (`RepairLine`), the healing on 无胶片 (Apple's decode).
//  The model types below are upstream's (`Model/LocalLayers.swift`, `Model/MaskFrame.swift`), trimmed to what is used.

import CoreGraphics
import Foundation
import simd

/// A point in S, normalised.
struct MaskPoint: Codable, Equatable, Hashable, Sendable {
    enum CodingKeys: String, CodingKey { case x = "x", y = "y" }
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

/// A shift in S, metric (units of the long edge): where a repair's patch is taken from, relative to the repair.
struct RepairShift: Codable, Equatable, Hashable, Sendable {
    enum CodingKeys: String, CodingKey { case dx = "dx", dy = "dy" }
    var dx: Double
    var dy: Double
    init(_ dx: Double, _ dy: Double) { self.dx = dx; self.dy = dy }
}

/// 除尘: one spot, a disc in S.
struct RepairSpot: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var centre: MaskPoint
    /// Metric: the healed disc's radius, its margin included.
    var radius: Double
    /// Where its patch comes from; nil: filled from its edge alone (no patch near it matched).
    var shift: RepairShift? = nil
}

struct PixelSize: Codable, Equatable, Hashable, Sendable {
    var width: Int
    var height: Int
}

/// A 3 × 3, row-major, on the column (x, y, 1).
struct MaskMatrix: Equatable, Sendable {
    var m: [Double]
    init(_ m: [Double]) { precondition(m.count == 9); self.m = m }
    static let identity = MaskMatrix([1, 0, 0, 0, 1, 0, 0, 0, 1])

    func apply(_ p: CGPoint) -> CGPoint {
        let x = Double(p.x), y = Double(p.y)
        var s = m[0] * x + m[1] * y + m[2], t = m[3] * x + m[4] * y + m[5]
        let w = m[6] * x + m[7] * y + m[8]
        if w != 1 { s /= w; t /= w }
        return CGPoint(x: s, y: t)
    }

    var inverted: MaskMatrix {
        let s = simd_double3x3(rows: [SIMD3(m[0], m[1], m[2]), SIMD3(m[3], m[4], m[5]), SIMD3(m[6], m[7], m[8])]).inverse
        return MaskMatrix([s[0][0], s[1][0], s[2][0], s[0][1], s[1][1], s[2][1], s[0][2], s[1][2], s[2][2]])
    }

    var key: String { m.map { String(format: "%.9g", $0) }.joined(separator: ",") }
}

enum Repairs {
    static let maxSpots = 200

    /// The heal of `spots` on a whole-photograph frame (S itself at this size).
    static func ask(_ spots: [RepairSpot], width: Int, height: Int) -> RepairPass.Ask {
        RepairPass.Ask(repairs: spots.map(RepairPass.Repair.init), key: "\(spots.hashValue)",
                       source: PixelSize(width: width, height: height), frameToSource: .identity, inside: nil)
    }
}
