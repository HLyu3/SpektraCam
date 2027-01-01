//  CameraStars.swift — the stars a photo was given in the camera (or in a desktop app), from the XMP text in its file.
//  Read as text: ImageIO says nothing about a RAW without its type, nor about the beginning of one, and the beginning is
//  all that is fetched of a photo in Photos.

import Foundation

enum CameraStars {
    /// A Sony RAW has them at 700 bytes, its JPEG at 48 000.
    static let head = 1 << 20

    /// 0…5; 0 when there are none, and for one marked rejected (-1).
    static func read(_ data: Data) -> Int {
        let head = data.prefix(head)
        var rest = head.startIndex..<head.endIndex
        while let found = head.range(of: Data("xmp:Rating".utf8), in: rest) {
            // <xmp:Rating>4</xmp:Rating> or xmp:Rating="4", not xmp:RatingSomething
            let after = head[found.upperBound...].prefix(4)
            if let sign = after.first, sign == UInt8(ascii: ">") || sign == UInt8(ascii: "=") {
                let digit = after.dropFirst().first { $0 != UInt8(ascii: "\"") && $0 != UInt8(ascii: "'") }
                return digit.map { (0...5).contains(Int($0) - 48) ? Int($0) - 48 : 0 } ?? 0
            }
            rest = found.upperBound..<head.endIndex
        }
        return 0
    }
}
