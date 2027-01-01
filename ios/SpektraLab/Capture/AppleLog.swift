//  AppleLog.swift — Apple Log and Apple Log 2, back to the scene. One curve (Apple's white papers, 2023 and 2025), two sets of
//  primaries: Rec. 2020 and Apple Wide Gamut. Checked against OpenColorIO's and colour-science's copies of the papers. The
//  system has no conversion of its own to use: ColorSync reads such a frame as ordinary Rec. 709-curve video.

import Foundation
import simd

enum AppleLog {
    private static let r0: Float = -0.05641088, rt: Float = 0.01, c: Float = 47.28711236
    private static let beta: Float = 0.00964052, gamma: Float = 0.08550479, delta: Float = 0.69336945

    /// A code (0…1 of the video range) → the light it stands for, 0.18 = mid grey; 1 is 12, six stops over it.
    static func linear(_ p: Float) -> Float {
        if p >= c * (rt - r0) * (rt - r0) { return exp2((p - delta) / gamma) - beta }
        return p > 0 ? (p / c).squareRoot() + r0 : r0
    }

    static func code(_ r: Float) -> Float {
        if r >= rt { return gamma * log2(r + beta) + delta }
        return r > r0 ? c * (r - r0) * (r - r0) : 0
    }

    /// Linear light in the log's primaries → linear ProPhoto RGB (D50, Bradford), what the engine is handed.
    static func toProPhoto(wide: Bool) -> simd_float3x3 {
        let from = wide ? Layer2LUT.toXYZ([0.725, 0.301], [0.221, 0.814], [0.068, -0.076], white: Layer2LUT.d65)
                        : Layer2LUT.toXYZ([0.708, 0.292], [0.170, 0.797], [0.131, 0.046], white: Layer2LUT.d65)
        let d50 = SIMD2(0.3457, 0.3585)
        let to = Layer2LUT.toXYZ([0.734699, 0.265301], [0.159597, 0.840403], [0.036598, 0.000105], white: d50)
        func xyz(_ c: SIMD2<Double>) -> SIMD3<Double> { SIMD3(c.x / c.y, 1, (1 - c.x - c.y) / c.y) }
        let cone = simd_double3x3(rows: [SIMD3(0.8951, 0.2664, -0.1614), SIMD3(-0.7502, 1.7135, 0.0367), SIMD3(0.0389, -0.0685, 1.0296)])
        let gain = (cone * xyz(d50)) / (cone * xyz(Layer2LUT.d65))
        let m = to.inverse * cone.inverse * simd_double3x3(diagonal: gain) * cone * from
        return simd_float3x3(columns: (SIMD3<Float>(m.columns.0), SIMD3<Float>(m.columns.1), SIMD3<Float>(m.columns.2)))
    }

    /// The luma of an ordinary video pixel (0…255) that stands for the light a 10-bit log code does: the viewfinder's meter
    /// and histogram are made for ordinary video.
    static let videoLevel: [UInt8] = (0..<1024).map { code in
        let scene = log2(max(linear((Float(code) - 64) / 876), 1e-6)), levels = ViewfinderCalibration.sceneLog2ByLuma
        return UInt8(levels.firstIndex { $0 >= scene } ?? 255)
    }
}
