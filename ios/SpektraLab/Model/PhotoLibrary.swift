//  PhotoLibrary.swift — the photographs the app keeps, and the look each one has.
//
//  The library is deliberately app-owned rather than a list of Photos
//  identifiers: a picked RAW has to stay readable after the picker result goes
//  away, and the wall has to render without asking the Photos database for
//  permission again. Originals live in Application Support, one thumbnail per
//  photo beside them, and a small JSON manifest carries the recipe.
//
//  A recipe is the *look*, not the photograph: film, paper, adjustments and
//  the physical film-edge/date-back choices. It never carries a crop, a date
//  or a person's shooting data, so pasting it across a selection does not
//  make every picture claim it was taken on the same day.

import Foundation
import UIKit
import UniformTypeIdentifiers

/// One photograph on the wall. The image is already decoded for display; the
/// original stays on disk so opening it or exporting it keeps full quality.
struct LibraryPhoto: Identifiable {
    let id: UUID
    var name: String
    var fileName: String
    var typeIdentifier: String?
    var pixelWidth: Int
    var pixelHeight: Int
    /// The source's display aspect before a film gate crops it. A rendered
    /// thumbnail may itself be a wide strip, so its size cannot be used to
    /// decide the next crop.
    var sourceAspect: Double
    var createdAt: Date
    var recipe: PhotoRecipe
    /// Crop and straighten belong to the photograph, not to the look (a pasted recipe leaves them).
    var crop: FrameCrop? = nil
    /// A half-frame pair: which two photographs this piece was composed from.
    var pair: PairSpec? = nil
    /// A double exposure: which two photographs, and how they were laid and lit.
    var double: DoubleSpec? = nil
    var favorite = false
    /// Shot with the app's camera (not imported).
    var captured = false
    /// The frame number on its film edge (1…36), given when it joined the wall.
    var frameNumber: Int? = nil
    /// A photo read in place from the system Photos library (no copy: `fileName` is empty).
    var assetID: String? = nil
    /// When it was last exported to Photos: its developed print exists outside SpektraLab.
    var exportedAt: Date? = nil
    /// When the picture was taken (EXIF, or the Photos asset's date); nil until read (`fillCaptureDates`).
    var capturedAt: Date? = nil
    /// The file it was imported from ("name|size|mtime"): importing that file again skips it while this photo
    /// is in the library; once deleted, it can come in again.
    var importedFrom: String? = nil
    /// 相机测光: how many EV this photo's linear decode sits under the camera's own develop of it (Apple's rendering,
    /// log-average brightness) — the exposure the camera metered. Measured once (`ViewModel.ensureCameraEV`).
    var cameraEV: Double? = nil
    /// The print last exported to Photos (its asset id) and the look it was developed with (`exportLookKey`): an
    /// export finds it and asks whether to replace it, saying whether the look changed since.
    var exportedAssetID: String? = nil
    var exportedLook: String? = nil
    var isEdited: Bool
    var thumbnail: UIImage

    var isRAW: Bool { typeIdentifier.flatMap(UTType.init)?.conforms(to: .rawImage) ?? false }

    /// The thumbnail has already been through ImageIO's orientation transform,
    /// so its size is the only aspect that is correct for both portrait and
    /// landscape source files.
    var aspect: Double {
        guard thumbnail.size.height > 0 else { return 3.0 / 2.0 }
        return Double(thumbnail.size.width / thumbnail.size.height)
    }

    var megapixels: Double {
        Double(pixelWidth * pixelHeight) / 1_000_000
    }
}

/// The manifest's row. `thumbnail` is not stored in JSON; it is the JPEG next
/// to the original, named from the id.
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
    /// A double exposure: which two photographs, and how they were laid and lit.
    var double: DoubleSpec? = nil
    var favorite: Bool? = nil
    var captured: Bool? = nil
    var frameNumber: Int? = nil
    var assetID: String? = nil
    var exportedAt: Date? = nil
    /// When the picture was taken (EXIF, or the Photos asset's date); nil until read (`fillCaptureDates`).
    var capturedAt: Date? = nil
    var importedFrom: String? = nil
    var cameraEV: Double? = nil
    var exportedAssetID: String? = nil
    var exportedLook: String? = nil
    var isEdited: Bool
}

enum LibraryThumbnail {
    static let maxPixel: CGFloat = 900

    /// Decode a display thumbnail without touching the engine. ImageIO's
    /// thumbnail path is also the cheapest way to honour EXIF orientation on
    /// JPEG/HEIC/RAW containers.
    static func from(data: Data, maxPixel: CGFloat = maxPixel) -> (UIImage, Int, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel),
        ]
        let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
        guard let cg else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? cg.width
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? cg.height
        return (UIImage(cgImage: cg), width, height)
    }

    static func downscale(_ image: UIImage, maxPixel: CGFloat = maxPixel) -> UIImage {
        let width = image.size.width
        let height = image.size.height
        guard width > 0, height > 0 else { return image }
        let factor = min(1, maxPixel / max(width, height))
        if factor >= 1 { return image }
        let size = CGSize(width: width * factor, height: height * factor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func downscale(_ cgImage: CGImage, maxPixel: CGFloat = maxPixel) -> UIImage {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        guard width > 0, height > 0 else { return UIImage(cgImage: cgImage) }
        let factor = min(1, maxPixel / max(width, height))
        let size = CGSize(width: width * factor, height: height * factor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: cgImage).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func saveJPEG(_ image: UIImage, to url: URL) throws {
        guard let data = image.jpegData(compressionQuality: 0.86) else {
            throw DecodeError.unreadable(String(localized: "缩略图无法编码"))
        }
        try data.write(to: url, options: .atomic)
    }

    static func placeholder() -> UIImage {
        let size = CGSize(width: 600, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.10, green: 0.10, blue: 0.11, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let symbol = UIImage(systemName: "photo")?.withTintColor(.white.withAlphaComponent(0.28),
                                                                     renderingMode: .alwaysOriginal)
            let side = size.width * 0.24
            symbol?.draw(in: CGRect(x: (size.width - side) / 2,
                                    y: (size.height - side) / 2,
                                    width: side, height: side))
        }
    }
}
