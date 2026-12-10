//  DecodedFrame.swift — a decoded photo as the engine takes it: float RGB, three channels, top row first, in linear
//  ProPhoto RGB (`ImageDecoder.linearProPhoto`).

import Foundation
import CoreGraphics

/// The frame's pixels: a Swift array, or the buffer the LibRaw decoder filled (handed on without a copy).
struct FloatRGBPixels: @unchecked Sendable {
    private let floats: [Float]?
    private let frame: LibRawFrame?
    let count: Int

    init(_ floats: [Float]) {
        self.floats = floats
        frame = nil
        count = floats.count
    }

    init(libraw frame: LibRawFrame) {
        floats = nil
        self.frame = frame
        count = frame.count
    }

    func withUnsafeBufferPointer<T>(_ body: (UnsafeBufferPointer<Float>) throws -> T) rethrows -> T {
        if let floats { return try floats.withUnsafeBufferPointer(body) }
        return try body(UnsafeBufferPointer(start: frame.flatMap { SPKLibRawFramePixels($0.ref) }, count: count))
    }

    func withUnsafeBytes<T>(_ body: (UnsafeRawBufferPointer) throws -> T) rethrows -> T {
        try withUnsafeBufferPointer { try body(UnsafeRawBufferPointer($0)) }
    }
}

/// Owns a frame from `SPKLibRawDecode` and frees it with the last reader.
final class LibRawFrame: @unchecked Sendable {
    let ref: SPKLibRawFrameRef
    let count: Int
    init(_ ref: SPKLibRawFrameRef, count: Int) { self.ref = ref; self.count = count }
    deinit { SPKLibRawFrameFree(ref) }
}

struct DecodedFrame: @unchecked Sendable {
    let pixels: FloatRGBPixels
    let width: Int
    let height: Int

    var megapixels: Double { Double(width * height) / 1_000_000 }

    /// The centre of the frame at `targetAspect` (width / height, so it says which way up).
    func centerCropped(toTargetAspect targetAspect: CGFloat) -> DecodedFrame {
        cropped(to: ImageDecoder.centerCrop(width: width, height: height, targetAspect: targetAspect))
    }

    func cropped(to box: (x: Int, y: Int, width: Int, height: Int)) -> DecodedFrame {
        guard box.width != width || box.height != height else { return self }
        let rowFloats = box.width * 3
        var out = [Float](repeating: 0, count: rowFloats * box.height)
        pixels.withUnsafeBufferPointer { source in
            guard let source = source.baseAddress else { return }
            out.withUnsafeMutableBufferPointer { out in
                for row in 0 ..< box.height {
                    (out.baseAddress! + row * rowFloats)
                        .update(from: source + ((box.y + row) * width + box.x) * 3, count: rowFloats)
                }
            }
        }
        return DecodedFrame(pixels: FloatRGBPixels(out), width: box.width, height: box.height)
    }
}

enum DecodeError: LocalizedError {
    case unreadable(String)
    case emptyImage
    case tooLarge(pixels: Int)

    var errorDescription: String? {
        switch self {
        case .unreadable(let why): "the image could not be read: \(why)"
        case .emptyImage: "the image is empty"
        case .tooLarge(let pixels): "this frame is \(pixels) pixels, too large to decode on this device"
        }
    }
}
