//  ImageDecoder.swift — a photo file in, the engine's frame out (`DecodedFrame`, linear ProPhoto RGB).
//
//  Order of tries:
//  1. A RAW (by ImageIO's type, the caller's hint or the file's signature) → Core Image's RAW filter, set up for a
//     scene-linear decode in `RAWDecodeSupport.m`. Refused when it returns an embedded preview or black.
//  2. → LibRaw (`LibRawDecodeSupport.mm`, upstream's decoder) for what Core Image cannot develop.
//  3. Anything else → Core Image's ordinary decode (JPEG, HEIF, PNG, TIFF…), colour-managed from the file's profile.
//  4. A TIFF that Core Image cannot read either → LibRaw, the last chance.
//  Core Image renders straight into float linear ProPhoto: no 8-bit step on the way.

import Foundation
import Accelerate
import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum ImageDecoder {
    /// The largest frame decoded at all (float RGB: 768 MB at this size).
    static let maxPixels = 64_000_000

    /// Settings › 预览尺寸: the editor's decode and the engine's live tier (`preview_long_edge`) share it.
    static let previewLongEdgeKey = "SpektraLab.previewLongEdge"
    static let previewLongEdgeChoices = [1280, 1920, 2560]
    static var previewLongEdge: Int {
        let chosen = UserDefaults.standard.integer(forKey: previewLongEdgeKey)
        return previewLongEdgeChoices.contains(chosen) ? chosen : 1920
    }

    /// Linear ProPhoto RGB (ROMM primaries, D50), the engine's input space — the same calibrated space as the Mac app.
    static let linearProPhoto: CGColorSpace? = {
        var white: [CGFloat] = [0.9642, 1, 0.8249], black: [CGFloat] = [0, 0, 0], gamma: [CGFloat] = [1, 1, 1]
        var matrix: [CGFloat] = [0.7976749, 0.2880402, 0, 0.1351917, 0.7118741, 0, 0.0313534, 0.0000857, 0.8252100]
        return CGColorSpace(calibratedRGBWhitePoint: &white, blackPoint: &black, gamma: &gamma, matrix: &matrix)
    }()

    private static let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) as Any,
        .workingFormat: CIFormat.RGBAh,
        .cacheIntermediates: false,
        .highQualityDownsample: true,
    ])

    /// What of a picture is drawn: its long edge, the shape it is cut to, and a part of that alone.
    private typealias Drawn = (maxLongEdge: Int?, targetAspect: CGFloat?, part: ((CIImage) -> CIImage)?)

    /// Decodes `data`, scaled to `maxLongEdge` (nil = full size) and, with `targetAspect` (width / height), cut to
    /// that shape about the centre before scaling. `part`: only what it makes of that picture is drawn, its lower left
    /// corner at zero. (Core Image's decodes alone: LibRaw's has to be decoded whole.)
    static func decode(data: Data, maxLongEdge: Int?, typeHint: UTType? = nil,
                       targetAspect: CGFloat? = nil, part: ((CIImage) -> CIImage)? = nil) throws -> DecodedFrame {
        let drawn: Drawn = (maxLongEdge, targetAspect, part)
        func byLibRaw(_ hint: UTType?, _ identifier: String?) throws -> DecodedFrame {
            guard part == nil else { throw DecodeError.unreadable("no part of a LibRaw decode") }
            return try libRaw(data, hint: hint, identifier: identifier, maxLongEdge: maxLongEdge, targetAspect: targetAspect)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            // ImageIO does not even open some RAWs (old Kodak, Mamiya…).
            if typeHint?.conforms(to: .rawImage) == true {
                return try byLibRaw(typeHint, typeHint?.identifier)
            }
            throw DecodeError.unreadable("not an image this system recognises")
        }
        let imageIOType = (CGImageSourceGetType(source) as String?).flatMap(UTType.init)
        let saidRAW = typeHint?.conforms(to: .rawImage) == true || imageIOType?.conforms(to: .rawImage) == true
        let hint = typeHint ?? inferredRAWTypeHint(for: data)
        // A picker can hand over a NEF or ARW as plain TIFF bytes: its maker signature is all that says RAW.
        let guessedRAW = !saidRAW && hint?.conforms(to: .rawImage) == true
        // Core Image's maker profile follows the identifier: a RAW type from ImageIO, else the hint.
        let identifier = imageIOType?.conforms(to: .rawImage) == true ? imageIOType?.identifier
            : hint?.conforms(to: .rawImage) == true ? hint?.identifier : imageIOType?.identifier
        var guessFailed: Error?

        if saidRAW || guessedRAW {
            if let frame = try? coreImageRAW(data, identifier: identifier, drawn: drawn) {
                return frame
            }
            do {
                return try byLibRaw(hint, identifier)
            } catch {
                guard guessedRAW else { throw error }
                guessFailed = error      // a TIFF can carry a maker name too: try it as a picture
            }
        }
        if let image = CIImage(data: data, options: [.applyOrientationProperty: true]) {
            return try pixels(from: image, drawn: drawn)
        }
        if isTIFF(data), guessFailed == nil {
            do { return try byLibRaw(hint, identifier) } catch {
                throw DecodeError.unreadable("Core Image could not decode this TIFF; \(error.localizedDescription)")
            }
        }
        if let guessFailed {
            throw DecodeError.unreadable("Core Image could not decode this TIFF; \(guessFailed.localizedDescription)")
        }
        throw DecodeError.unreadable("Core Image could not decode this image")
    }

    /// Core Image's RAW develop, or nil (→ LibRaw) when it has none, gives a preview-sized frame (iOS 27 answers a
    /// NEF with its 160 × 120 thumbnail) or develops to black (iOS 27, X-T30 II compressed RAF).
    private static func coreImageRAW(_ data: Data, identifier: String?,
                                     drawn: Drawn) throws -> DecodedFrame? {
#if DEBUG
        if ProcessInfo.processInfo.environment["SPEKTRAFILM_FORCE_LIBRAW"] == "1" { return nil }
#endif
        NSLog("SpektraLab decode: Core Image RAW %@", identifier ?? "?")
        guard let image = SPKDecodeRAWImage(data, identifier) else { return nil }
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty else { return nil }
        // Half the file's long edge allows a 2× reduced develop; never under 1024 px, a thumbnail.
        let declared = ExportWriter.pixelSize(of: data).map { max($0.width, $0.height) } ?? 0
        guard max(extent.width, extent.height) >= max(1024, CGFloat(declared) / 2) else {
            NSLog("SpektraLab Core Image RAW returned %dx%d; using LibRaw", Int(extent.width), Int(extent.height))
            return nil
        }
        guard !isBlack(image) else {
            NSLog("SpektraLab Core Image RAW returned black; using LibRaw")
            return nil
        }
        return try pixels(from: SonyLens.corrected(image, data: data), drawn: drawn)
    }

    /// LibRaw's develop, scaled by Core Image's exposure so both decoders agree (upstream's `--scale`): the file's
    /// baseline exposure as Core Image reads it, plus the one stop our Core Image decode adds.
    static func libRaw(_ data: Data, hint: UTType?, identifier: String?, maxLongEdge: Int?,
                       targetAspect: CGFloat?) throws -> DecodedFrame {
        let ext = (hint?.preferredFilenameExtension ?? UTType(identifier ?? "")?.preferredFilenameExtension)?.lowercased()
        // Not in the bundled LibRaw 0.22: Foveon X3F (dropped in 0.21), GoPro GPR (needs the GPR SDK).
        if ext == "x3f" || identifier?.contains("x3f") == true {
            throw DecodeError.unreadable(String(localized: "暂不支持 Sigma Foveon（X3F）RAW"))
        }
        if ext == "gpr" || identifier == "com.gopro.gpr" { throw DecodeError.unreadable(String(localized: "暂不支持 GoPro GPR RAW")) }
        NSLog("SpektraLab decode: LibRaw %@", identifier ?? "?")
        let baseline = CIRAWFilter(imageData: data, identifierHint: identifier).map { Double($0.baselineExposure) } ?? 0
        var width = 0, height = 0
        guard let ref = SPKLibRawDecode(data, ext, maxLongEdge ?? 0, Double(targetAspect ?? 0),
                                        exp2(1 + (baseline.isFinite ? baseline : 0)), &width, &height)
        else {
            let why = String(cString: SPKLibRawLastError())
            throw DecodeError.unreadable(why.isEmpty ? "Apple RAW and the bundled LibRaw decoder both refused this file" : why)
        }
        let frame = LibRawFrame(ref, count: width * height * 3)
        guard width > 0, height > 0 else { throw DecodeError.emptyImage }
        NSLog("SpektraLab decode: LibRaw done %dx%d", width, height)
        return DecodedFrame(pixels: FloatRGBPixels(libraw: frame), width: width, height: height)
    }

    /// Renders `image`, as much of it as is `drawn`, into the engine's frame: float linear ProPhoto.
    private static func pixels(from image: CIImage, drawn: Drawn) throws -> DecodedFrame {
        guard let space = linearProPhoto else { throw DecodeError.unreadable("linear ProPhoto RGB is unavailable") }
        var image = image
        guard !image.extent.isInfinite, !image.extent.isEmpty else { throw DecodeError.emptyImage }
        if let targetAspect = drawn.targetAspect {
            let e = image.extent
            let box = centerCrop(width: Int(e.width.rounded()), height: Int(e.height.rounded()), targetAspect: targetAspect)
            image = image.cropped(to: CGRect(x: e.minX + CGFloat(box.x), y: e.minY + CGFloat(box.y),
                                             width: CGFloat(box.width), height: CGFloat(box.height)))
        }
        image = image.noLonger(than: drawn.maxLongEdge ?? .max)
        if let part = drawn.part { image = part(image) }
        let width = Int(image.extent.width), height = Int(image.extent.height)
        guard width > 0, height > 0 else { throw DecodeError.emptyImage }
        guard width * height <= maxPixels else { throw DecodeError.tooLarge(pixels: width * height) }

        // Core Image has no three-channel float format: RGBA, then vImage drops the alpha.
        var rgba = [Float](repeating: 0, count: width * height * 4)
        var rgb = [Float](repeating: 0, count: width * height * 3)
        rgba.withUnsafeMutableBytes { rgba in
            GPUWork.run {
                context.render(image, toBitmap: rgba.baseAddress!, rowBytes: width * 16, bounds: image.extent, format: .RGBAf, colorSpace: space)
            }
            rgb.withUnsafeMutableBytes { rgb in
                var from = vImage_Buffer(data: rgba.baseAddress, height: vImagePixelCount(height),
                                         width: vImagePixelCount(width), rowBytes: width * 16)
                var to = vImage_Buffer(data: rgb.baseAddress, height: vImagePixelCount(height),
                                       width: vImagePixelCount(width), rowBytes: width * 12)
                _ = vImageConvert_RGBAFFFFtoRGBFFF(&from, &to, vImage_Flags(kvImageNoFlags))
            }
        }
        return DecodedFrame(pixels: FloatRGBPixels(rgb), width: width, height: height)
    }

    /// The centred box of `targetAspect` (width / height) in a `width` × `height` frame.
    static func centerCrop(width: Int, height: Int, targetAspect: CGFloat) -> (x: Int, y: Int, width: Int, height: Int) {
        guard width > 0, height > 0, targetAspect.isFinite, targetAspect > 0 else { return (0, 0, max(width, 1), max(height, 1)) }
        let fitsWide = CGFloat(width) / CGFloat(height) > targetAspect
        let w = fitsWide ? max(1, min(width, Int((CGFloat(height) * targetAspect).rounded()))) : width
        let h = fitsWide ? height : max(1, min(height, Int((CGFloat(width) / targetAspect).rounded())))
        return ((width - w) / 2, (height - h) / 2, w, h)
    }

    /// A RAW type from the file's own bytes, for RAWs that arrive without their extension (ImageIO then sees the
    /// TIFF shell). Nil for anything that is not a camera container.
    static func inferredRAWTypeHint(for data: Data) -> UTType? {
        let head = data.prefix(2_000_000)
        func starts(_ bytes: [UInt8]) -> Bool { head.starts(with: bytes) }
        func mentions(_ text: String) -> Bool { head.range(of: Data(text.utf8)) != nil }
        let ext: String? =
            starts([0x49, 0x49, 0x55, 0x00]) ? "rw2"
            : starts([0x49, 0x49, 0x52, 0x4F]) || starts([0x4D, 0x4D, 0x4F, 0x52]) ? "orf"
            : head.count > 12 && head.dropFirst(4).prefix(8).elementsEqual("ftypcrx ".utf8) ? "cr3"
            : mentions("FUJIFILMCCD-RAW") ? "raf"
            : !isTIFF(data) ? nil
            : mentions("SONY") ? "arw"
            : mentions("NIKON") || mentions("Nikon") ? "nef"
            : mentions("Canon") ? "cr2"
            : mentions("DNG") ? "dng"
            : nil
        return ext.flatMap { UTType(filenameExtension: $0) }
    }

    private static func isTIFF(_ data: Data) -> Bool {
        data.starts(with: [0x49, 0x49, 0x2A, 0x00]) || data.starts(with: [0x4D, 0x4D, 0x00, 0x2A])
    }

    /// A RAW in memory the system takes for a TIFF until it is told whose it is: Sony's, Pentax's and Samsung's then have no picture and no
    /// EXIF at all, Nikon's its small preview. `type`: as the library knows it; without one it is guessed. Nil for everything
    /// else, a real TIFF made from such a RAW too.
    private static func untoldRAW(_ data: Data, _ type: UTType?) -> (source: CGImageSource, type: UTType, props: [CFString: Any])? {
        guard isTIFF(data), let plain = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetType(plain) as String? == UTType.tiff.identifier
        else { return nil }
        for type in [type, inferredRAWTypeHint(for: data)].compactMap({ $0 }) where type.conforms(to: .rawImage) {
            if let told = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceTypeIdentifierHint: type.identifier] as CFDictionary),
               let props = CGImageSourceCopyPropertiesAtIndex(told, 0, nil) as? [CFString: Any] { return (told, type, props) }
        }
        return nil
    }

    /// What the file says of itself (EXIF, GPS, maker).
    static func properties(of data: Data, type: UTType? = nil) -> [CFString: Any]? {
        let plain = CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
        guard let told = untoldRAW(data, type)?.props else { return plain }
        func exif(_ p: [CFString: Any]?) -> Int { (p?[kCGImagePropertyExifDictionary] as? [CFString: Any])?.count ?? 0 }
        // A Kodak's has its EXIF when told, though still no size.
        return told[kCGImagePropertyPixelWidth] != nil || exif(told) > exif(plain) ? told : plain
    }

    /// The photograph as the system shows it, upright: a RAW with Apple's look.
    static func systemPicture(_ data: Data, type: UTType? = nil) -> CIImage? {
        if let told = untoldRAW(data, type), told.props[kCGImagePropertyPixelWidth] != nil {
            return CIRAWFilter(imageData: data, identifierHint: told.type.identifier)?.outputImage
        }
        return CIImage(data: data, options: [.applyOrientationProperty: true])
    }

    /// The camera's own picture inside such a RAW, upright: there in no time, where a develop takes a second and a half. Nil when it does
    /// not show the whole photograph: another shape, or black bars where the camera was set to one (16:9, 1:1).
    static func ownPreview(of data: Data, type: UTType?, maxPixel: CGFloat) -> CGImage? {
        guard let told = untoldRAW(data, type), let size = ExportWriter.pixelSize(of: data),
              let image = CGImageSourceCreateThumbnailAtIndex(told.source, 0, [
                kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel)] as CFDictionary) else { return nil }
        func shape(_ w: Int, _ h: Int) -> Double { Double(max(w, h)) / Double(max(min(w, h), 1)) }
        guard abs(shape(image.width, image.height) / shape(size.width, size.height) - 1) < 0.02 else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height), picture = CIImage(cgImage: image)
        let edges = [CGRect(x: 0, y: 0, width: w, height: 4), CGRect(x: 0, y: 0, width: 4, height: h)]
        return edges.contains { isBlack(picture.cropped(to: $0)) } ? nil : image
    }

    /// 相机测光: the EV between the camera's own develop of a file (Core Image's default rendering — what Photos
    /// shows, the brightness the camera metered for) and this decoder's linear decode of it, by log-average
    /// luminance at a small size. Developing the linear frame this much brighter, without the engine's own meter, puts
    /// it where the camera exposed it (measured 2026-11-16: a 4× kitchen RAW and a 48 MP ProRAW both land right,
    /// where re-metering blew the kitchen out). Nil when either side cannot be read.
    nonisolated static func cameraExposureEV(data: Data, typeHint: UTType?) -> Double? {
        guard let space = linearProPhoto,
              var apple = systemPicture(data, type: typeHint),
              let ours = try? decode(data: data, maxLongEdge: 512, typeHint: typeHint) else { return nil }
        let long = max(apple.extent.width, apple.extent.height)
        if long > 512 { apple = apple.transformed(by: CGAffineTransform(scaleX: 512 / long, y: 512 / long)) }
        let e = apple.extent.integral
        let w = Int(e.width), h = Int(e.height)
        guard w > 0, h > 0 else { return nil }
        var px = [Float](repeating: 0, count: w * h * 4)
        let placed = apple.transformed(by: CGAffineTransform(translationX: -e.origin.x, y: -e.origin.y))
        GPUWork.run {
            CIContext(options: [.cacheIntermediates: false]).render(
                placed, toBitmap: &px, rowBytes: w * 16, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: space)
        }
        func logAverage(_ count: Int, _ at: (Int) -> (Float, Float)) -> Double {
            var sum = 0.0
            for i in 0..<count { let (r, g) = at(i); sum += log2(max(0.288 * Double(r) + 0.712 * Double(g), 1e-5)) }
            return sum / Double(max(count, 1))
        }
        let a = logAverage(w * h) { (px[$0 * 4], px[$0 * 4 + 1]) }
        let b = ours.pixels.withUnsafeBufferPointer { p in logAverage(ours.width * ours.height) { (p[$0 * 3], p[$0 * 3 + 1]) } }
        let ev = a - b
        return ev.isFinite ? min(max(ev, -6), 6) : nil
    }

    /// Every pixel (near) black: a develop that failed without saying so.
    static func isBlack(_ image: CIImage) -> Bool {
        guard let average = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image,
                                     kCIInputExtentKey: CIVector(cgRect: image.extent)])?.outputImage else { return false }
        var px = [Float](repeating: 0, count: 4)
        GPUWork.run {
            CIContext(options: [.cacheIntermediates: false])
                .render(average, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                        format: .RGBAf, colorSpace: nil)
        }
        return max(px[0], px[1], px[2]) < 0.0005
    }
}
