//  PhotoLibrary.swift — a photo on the 底片 wall, its row in library.json, and its thumbnail.
//
//  The library keeps its own copies (or a link to a Photos asset), a thumbnail beside each, and one JSON manifest.
//  A photo's look (`PhotoRecipe`) is kept apart from what belongs to the picture itself — crop, dates, where it
//  came from — so pasting a look over a selection leaves those alone.
//
//  The manifest's keys are these property names: never rename one; a new field is optional.

import Foundation
import UIKit
import UniformTypeIdentifiers

/// One photo on the wall.
struct LibraryPhoto: Identifiable {
    let id: UUID
    var name: String
    /// The original's file in the library folder; empty for a photo linked from Photos (`assetID`).
    var fileName: String
    var typeIdentifier: String?
    var pixelWidth: Int
    var pixelHeight: Int
    /// The original's width / height, before any film gate (a developed thumbnail may be a wide strip).
    var sourceAspect: Double
    var createdAt: Date
    var recipe: PhotoRecipe
    /// Crop, straighten, perspective, turns: the photo's own, not the look's.
    var crop: FrameCrop? = nil
    /// A half-frame pair: the two photos it was made from and how.
    var pair: PairSpec? = nil
    /// A double exposure: the two photos and how they were laid and lit.
    var double: DoubleSpec? = nil
    var favorite = false
    /// 星级: 1…5, 0 for none.
    var rating = 0
    /// Shot with the app's camera.
    var captured = false
    /// 1…36, for the film edge.
    var frameNumber: Int? = nil
    /// The Photos asset it is read from in place.
    var assetID: String? = nil
    /// When its print last went to Photos.
    var exportedAt: Date? = nil
    /// When it was taken (EXIF or the asset's date); nil until `fillCaptureDates` reads it.
    var capturedAt: Date? = nil
    var takenAt: Date { capturedAt ?? createdAt }
    /// "name|size|mtime" of the file it was imported from: the same file is skipped while this photo is here.
    var importedFrom: String? = nil
    /// 相机测光: EV between the linear decode and the camera's own develop of the file (`ensureCameraEV`).
    var cameraEV: Double? = nil
    /// The print last saved to Photos and the look it had (`exportLookKey`), so the next export can offer to replace it.
    var exportedAssetID: String? = nil
    var exportedLook: String? = nil
    /// 虚拟副本: the photo whose original this shares.
    var variantOf: UUID? = nil
    /// Brought back from 最近删除: the automatic cleaning leaves it alone from then on.
    var spared = false
    var isEdited: Bool
    var thumbnail: UIImage

    var isRAW: Bool { typeIdentifier.flatMap(UTType.init)?.conforms(to: .rawImage) ?? false }

    /// The thumbnail's shape: it is already upright, so this is right for portrait and landscape alike.
    var aspect: Double {
        thumbnail.size.height > 0 ? Double(thumbnail.size.width / thumbnail.size.height) : 1.5
    }

    var megapixels: Double { Double(pixelWidth * pixelHeight) / 1_000_000 }
}

/// A photo's row in library.json: everything but the thumbnail, which is `<id>-thumb.jpg` beside the original.
struct LibraryManifestEntry: Codable {
    var id: UUID
    var name: String
    var fileName: String
    var typeIdentifier: String?
    var pixelWidth: Int
    var pixelHeight: Int
    var sourceAspect: Double
    var createdAt: Date
    var recipe: PhotoRecipe
    var crop: FrameCrop? = nil
    var pair: PairSpec? = nil
    var double: DoubleSpec? = nil
    var favorite: Bool? = nil
    var rating: Int? = nil
    var captured: Bool? = nil
    var frameNumber: Int? = nil
    var assetID: String? = nil
    var exportedAt: Date? = nil
    var capturedAt: Date? = nil
    var importedFrom: String? = nil
    var cameraEV: Double? = nil
    var exportedAssetID: String? = nil
    var exportedLook: String? = nil
    var variantOf: UUID? = nil
    var spared: Bool? = nil
    var isEdited: Bool
}

/// The wall's thumbnails: small, upright, opaque JPEGs.
enum LibraryThumbnail {
    static let maxPixel: CGFloat = 900

    /// An upright thumbnail of an image file through ImageIO (no engine).
    static func from(data: Data, maxPixel: CGFloat = maxPixel) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true,
                       kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel)] as CFDictionary
        return (CGImageSourceCreateThumbnailAtIndex(source, 0, options) ?? CGImageSourceCreateImageAtIndex(source, 0, nil))
            .map { UIImage(cgImage: $0) }
    }

    /// No picture of the photograph: none, a RAW's tiny preview (Mamiya MEF's 192 × 144) or a black one (Kodak DCR).
    static func isPoor(_ image: UIImage?) -> Bool {
        guard let image else { return true }
        return max(image.size.width, image.size.height) < 600 || image.cgImage.map { ImageDecoder.isBlack(CIImage(cgImage: $0)) } == true
    }

    /// The picture at most `maxPixel` on its long edge, on black.
    static func downscale(_ image: CGImage, maxPixel: CGFloat = maxPixel) -> UIImage {
        let long = CGFloat(max(image.width, image.height))
        guard long > 0 else { return UIImage(cgImage: image) }
        let scale = min(1, maxPixel / long)
        return draw(CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)) { box in
            UIImage(cgImage: image).draw(in: box)
        }
    }

    /// Returns the picture as read back from the file: what the library holds must not be a bitmap (2 MB a photo; an
    /// import or a paste over hundreds kept them all).
    @discardableResult
    static func saveJPEG(_ image: UIImage, to url: URL) throws -> UIImage {
        // A 10-bit picture's own thumbnail (a pair, an exported HEIF brought back) may not go into a JPEG as it is.
        guard let data = image.jpegData(compressionQuality: 0.86)
                ?? image.cgImage.flatMap({ downscale($0).jpegData(compressionQuality: 0.86) }) else {
            throw DecodeError.unreadable(String(localized: "缩略图无法编码"))
        }
        try data.write(to: url, options: .atomic)
        return UIImage(contentsOfFile: url.path) ?? image
    }

    /// A grey tile with a photo symbol, for a file no thumbnail could be made of.
    static let placeholder = draw(CGSize(width: 600, height: 600), ground: UIColor(white: 0.1, alpha: 1)) { box in
        let side = box.width * 0.24
        UIImage(systemName: "photo")?.withTintColor(.white.withAlphaComponent(0.28), renderingMode: .alwaysOriginal)
            .draw(in: CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side))
    }

    /// An opaque 1×-scale image of `size`, filled with `ground`, then `content`.
    private static func draw(_ size: CGSize, ground: UIColor = .black, _ content: (CGRect) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let box = CGRect(origin: .zero, size: size)
            ground.setFill()
            context.fill(box)
            content(box)
        }
    }
}

extension URL {
    /// A copy of a list this build cannot read, beside it: the next save would write a shorter one over it.
    func keepAside() {
        let name = "\(deletingPathExtension().lastPathComponent)-unreadable-\(Int(Date().timeIntervalSince1970)).json"
        try? FileManager.default.copyItem(at: self, to: deletingLastPathComponent().appendingPathComponent(name))
        NSLog("SpektraLab library: %@ unreadable, kept as %@", lastPathComponent, name)
    }
}
