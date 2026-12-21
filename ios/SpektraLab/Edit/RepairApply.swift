//  RepairApply.swift — 修复 on the app's frames: the heal on a decoded frame, a patch chosen for a new spot, and a tap
//  on the shown picture taken back to the photograph. The model is `Repair.swift`, the healing `RepairPass.swift`.

import CoreGraphics
import Foundation

extension Repairs {
    /// `spot` with its patch chosen on `frame` (a whole-photograph decode, before the others are healed into it).
    static func choosingShift(_ spot: RepairSpot, others: [RepairSpot], on frame: DecodedFrame) -> RepairSpot {
        let ask = ask(others + [spot], width: frame.width, height: frame.height)
        let map = RepairPass.Map(ask, width: frame.width, height: frame.height)
        let occupied = RepairPass.occupancy(others.map(RepairPass.Repair.init), map: map, width: frame.width, height: frame.height)
        var out = spot
        out.shift = frame.pixels.withUnsafeBufferPointer { buf in
            buf.baseAddress.flatMap {
                RepairPass.chooseShift(RepairPass.Repair(spot), map: map, image: $0, width: frame.width, height: frame.height,
                                       channels: 3, occupied: occupied)
            }
        }
        return out
    }
}

extension DecodedFrame {
    /// The frame with `spots` healed. In place, as `balanced`: every caller owns a frame it has just decoded. The frame
    /// must be the whole photograph (before `applying(crop)`).
    nonisolated func healed(_ spots: [RepairSpot]?) -> DecodedFrame {
        guard let spots, !spots.isEmpty, width > 0, height > 0 else { return self }
        pixels.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            RepairPass.heal(Repairs.ask(spots, width: width, height: height), into: UnsafeMutablePointer(mutating: base),
                            width: width, height: height, channels: 3)
        }
        return self
    }
}

extension FrameCrop {
    /// A point of the picture shown (normalised, after crop, straighten, turns and mirror) on the photograph
    /// (normalised S). The inverse of `DecodedFrame.applying`, point by point.
    func sourcePoint(shown n: CGPoint, source: CGSize) -> CGPoint {
        var (x, y) = (Double(n.x), Double(n.y))
        switch quarterTurns {          // `orient` read backwards
        case 1: (x, y) = (y, 1 - x)
        case 2: (x, y) = (1 - x, 1 - y)
        case 3: (x, y) = (1 - y, x)
        default: break
        }
        if mirrored == true { x = 1 - x }
        let r = rect(in: source)
        let p = sourcePoint(CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height), in: source)
        return CGPoint(x: p.x / max(source.width, 1), y: p.y / max(source.height, 1))
    }

    /// The shown picture's long edge, in the photograph's pixels.
    func shownLongEdge(source: CGSize) -> Double {
        let r = rect(in: source)
        return Double(max(r.width, r.height))
    }
}
