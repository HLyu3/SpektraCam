//  ViewModel+Wall.swift — the wall's photos (thumbnails, delete, favourites), negatives' cleanup and culling. Split out of ViewModel+Library.swift (2026-12-03).

import Foundation
import SwiftUI
import Metal
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import ImageIO
import CoreImage
import Observation

extension ViewModel {
    // MARK: - the photo wall


    static let clipboardRecipeKey = "SpektraLab.clipboardRecipe"

    static let clipboardRecipeSourceKey = "SpektraLab.clipboardRecipeSource"

    var libraryRootURL: URL { libraryRoot }

    var libraryRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("SpektraLabLibrary", isDirectory: true)
    }

    func thumbnailURL(for id: UUID) -> URL {
        libraryRoot.appendingPathComponent("\(id.uuidString)-thumb.jpg")
    }

    /// The original's bytes: the file in the library folder, or the system Photos asset it reads in place.
    /// The photo's original as the camera made it (Apple's default develop for a RAW), through its crop and turns,
    /// ≤ `longEdge`: the viewer's 按住看原图.
    func originalPreview(for id: UUID, longEdge: CGFloat = 2048) async -> UIImage? {
        guard let photo = library.first(where: { $0.id == id }), let data = try? await originalData(for: photo) else { return nil }
        let crop = photo.crop
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let (image, _, _) = LibraryThumbnail.from(data: data, maxPixel: longEdge), let cg = image.cgImage else { return nil }
            guard let crop, !crop.isIdentity else { return image }
            return crop.render(cg, space: cg.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3)!).map { UIImage(cgImage: $0) } ?? image
        }.value
    }

    /// What the camera recorded in a photo's original (照片信息).
    struct CaptureInfo: Sendable { var camera, lens, exposure: String?; var date: Date?; var bytes: Int64? }

    func captureInfo(for id: UUID) async -> CaptureInfo? {
        guard let photo = library.first(where: { $0.id == id }), let data = try? await originalData(for: photo) else { return nil }
        return await Task.detached(priority: .userInitiated) { Self.captureInfo(data) }.value
    }

    nonisolated static func captureInfo(_ data: Data) -> CaptureInfo {
        var info = CaptureInfo(bytes: Int64(data.count))
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return info }
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let model = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let camera = model.lowercased().hasPrefix(make.lowercased()) ? model : [make, model].filter { !$0.isEmpty }.joined(separator: " ")
        info.camera = camera.isEmpty ? nil : camera
        info.lens = exif[kCGImagePropertyExifLensModel] as? String
        var parts: [String] = []
        if let f = exif[kCGImagePropertyExifFNumber] as? Double { parts.append(String(format: "f/%.1f", f)) }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
            parts.append(t >= 1 ? String(format: "%.1f s", t) : "1/\(Int((1 / t).rounded())) s")
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { parts.append("ISO \(iso)") }
        if let mm = exif[kCGImagePropertyExifFocalLength] as? Double {
            let eq = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Int
            parts.append(String(format: "%.0f mm", mm) + (eq.map { $0 > 0 && abs(Double($0) - mm) > 1 ? String(localized: "（等效 \($0) mm）") : "" } ?? ""))
        }
        if let bias = exif[kCGImagePropertyExifExposureBiasValue] as? Double, abs(bias) > 0.01 { parts.append(String(format: "%+.1f EV", bias)) }
        info.exposure = parts.isEmpty ? nil : parts.joined(separator: "  ")
        if let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            info.date = f.date(from: s)
        }
        return info
    }

    func originalData(for photo: LibraryPhoto) async throws -> Data {
        if let assetID = photo.assetID {
            guard let asset = PhotoAssets.asset(assetID) else {
                throw DecodeError.unreadable(String(localized: "这张照片已经不在系统相册里了"))
            }
            return try await PhotoAssets.originalData(asset).data
        }
        return try Data(contentsOf: originalURL(for: photo), options: [.mappedIfSafe])
    }

    /// 导出原片: the original as it came in (a RAW stays RAW, untouched), under its own name, to the share sheet.
    func shareOriginal(_ id: UUID) async {
        guard libraryBusy == nil, let photo = library.first(where: { $0.id == id }) else { return }
        libraryBusy = String(localized: "正在读取原片…")
        defer { libraryBusy = nil }
        let fileName: String
        if let assetID = photo.assetID {
            let resource = PhotoAssets.asset(assetID).flatMap(PhotoAssets.originalResource)
            fileName = resource?.originalFilename ?? photo.name
        } else {
            let ext = (photo.fileName as NSString).pathExtension
            fileName = ext.isEmpty ? photo.name : "\(photo.name).\(ext)"
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Originals/\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(fileName.replacingOccurrences(of: "/", with: "-"))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if photo.assetID == nil {
                try FileManager.default.copyItem(at: originalURL(for: photo), to: url)
            } else {
                try await originalData(for: photo).write(to: url)
            }
        } catch {
            libraryMessage = String(localized: "导出原片失败：\(error.localizedDescription)")
            try? FileManager.default.removeItem(at: folder)
            return
        }
        ShareController.present(url: url) { try? FileManager.default.removeItem(at: folder) }
    }

    /// Open a photo from the system library (linking it first if it has no SpektraLab entry yet).
    func openAsset(_ localIdentifier: String) async {
        guard libraryBusy == nil else { return }
        libraryBusy = String(localized: "正在从相册读取…")
        let id = await linkAsset(localIdentifier)
        libraryBusy = nil
        if let id { await openLibraryPhoto(id) }
    }

    /// The SpektraLab entry of a system photo, made the first time it is needed: its look, crop and
    /// developed thumbnail — never a copy of the original. Nil when the photo is gone.
    func linkAsset(_ localIdentifier: String) async -> UUID? {
        if let linked = library.first(where: { $0.assetID == localIdentifier }) { return linked.id }
        // In 最近删除: it comes back with its look, rather than a second entry beside it.
        if let trashed = trash.first(where: { $0.photo.assetID == localIdentifier }) {
            restoreFromTrash([trashed.id])
            return trashed.id
        }
        guard let asset = PhotoAssets.asset(localIdentifier) else {
            libraryMessage = String(localized: "这张照片已经不在系统相册里了")
            return nil
        }
        let resource = PhotoAssets.originalResource(asset)
        let thumbnail = await PhotoAssets.thumbnail(asset, side: LibraryThumbnail.maxPixel) ?? LibraryThumbnail.placeholder()
        let id = UUID()
        try? LibraryThumbnail.saveJPEG(thumbnail, to: thumbnailURL(for: id))
        let w = max(asset.pixelWidth, 1), h = max(asset.pixelHeight, 1)
        let name = resource.map { ($0.originalFilename as NSString).deletingPathExtension } ?? String(localized: "相册照片")
        let photo = LibraryPhoto(id: id, name: name, fileName: "", typeIdentifier: resource?.uniformTypeIdentifier,
                                 pixelWidth: w, pixelHeight: h, sourceAspect: Double(w) / Double(h),
                                 createdAt: asset.creationDate ?? Date(), recipe: newPhotoRecipe,
                                 frameNumber: CameraBody.takeFrame(), assetID: localIdentifier,
                                 isEdited: false, thumbnail: thumbnail)
        library.insert(photo, at: 0)
        saveLibraryManifest()
        return id
    }

    /// Drop the entries of system photos that were deleted in Photos (their look and thumbnail).
    /// Only with full access: under limited access a photo outside the selection looks deleted.
    func pruneDeletedAssets() {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
        let linked = (library + trash.map(\.photo)).compactMap(\.assetID)
        guard !linked.isEmpty else { return }
        var alive = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: linked, options: nil).enumerateObjects { a, _, _ in
            alive.insert(a.localIdentifier)
        }
        // In 最近删除 too: restored, such an entry would never open.
        let goneTrash = Set(trash.filter { $0.photo.assetID.map { !alive.contains($0) } ?? false }.map(\.id))
        if !goneTrash.isEmpty { purgeTrash(goneTrash) }
        let gone = Set(library.filter { $0.assetID.map { !alive.contains($0) } ?? false }.map(\.id))
            .subtracting(editingPhotoID.map { [$0] } ?? [])
        guard !gone.isEmpty else { return }
        for id in gone {
            try? FileManager.default.removeItem(at: thumbnailURL(for: id))
            try? FileManager.default.removeItem(at: largeDevelopURL(for: id))
            try? FileManager.default.removeItem(at: previewFrameURL(for: id))
            try? FileManager.default.removeItem(at: historyURL(for: id))
        }
        resetLightTableScales(Array(gone))
        if let source = recipeSourcePhotoID, gone.contains(source) {
            recipeSourcePhotoID = nil
            UserDefaults.standard.removeObject(forKey: Self.clipboardRecipeSourceKey)
        }
        library.removeAll { gone.contains($0.id) }
        saveLibraryManifest()
        NSLog("SpektraLab library: dropped %d photos deleted in Photos", gone.count)
    }

    // MARK: - negatives


    /// Days a shot's negative is kept once its print is in Photos; 0 keeps it for good.
    static let negativeKeepDaysKey = "SpektraLab.negativeKeepDays"

    static var negativeKeepDays: Int {
        UserDefaults.standard.object(forKey: negativeKeepDaysKey) as? Int ?? 7
    }

    /// Shots whose negative may go: taken with SpektraLab's camera, kept as a file here, and already
    /// exported to Photos — a shot never exported is never removed (it would be gone for good).
    func expendableNegatives(olderThanDays days: Int?) -> [LibraryPhoto] {
        let cutoff = days.map { Date().addingTimeInterval(-Double($0) * 86_400) }
        // Counted from the export (as Settings says), not the shot; a look changed since its print is kept.
        return library.filter { p in
            guard p.captured, p.assetID == nil, !p.fileName.isEmpty, p.id != editingPhotoID,
                  let exported = p.exportedAt, cutoff.map({ exported < $0 }) ?? true else { return false }
            return p.exportedLook.map { $0 == exportLookKey(recipe: p.recipe, crop: p.crop.flatMap { $0.isIdentity ? nil : $0 }) } ?? true
        }
    }

    func negativeBytes(_ photos: [LibraryPhoto]) -> Int64 {
        photos.reduce(0) { $0 + Int64((try? originalURL(for: $1).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Remove expired negatives (on becoming active). Their prints stay in Photos. Shots never
    /// exported go only if the person chose an age for them (Settings › 未导出的照片).
    func pruneExpiredNegatives() {
        let days = Self.negativeKeepDays
        let old = days > 0 ? expendableNegatives(olderThanDays: days) : []
        let unexportedDays = Self.unexportedDeleteDays
        let forgotten = unexportedDays > 0 ? unexportedShots(olderThanDays: unexportedDays) : []
        guard !old.isEmpty || !forgotten.isEmpty else { return }
        NSLog("SpektraLab negatives: removing %d exported, %d never exported", old.count, forgotten.count)
        deletePhotos(Set((old + forgotten).map(\.id)))
        libraryMessage = forgotten.isEmpty
            ? String(localized: "已清理 \(old.count) 张超过 \(days) 天、已导出的底片")
            : String(localized: "已清理 \(old.count + forgotten.count) 张底片（其中 \(forgotten.count) 张超过 \(unexportedDays) 天未导出）")
    }

    // MARK: - culling


    /// Days after which never-exported shots are removed; 0 (the default) never.
    static let unexportedDeleteDaysKey = "SpektraLab.unexportedDeleteDays"

    static var unexportedDeleteDays: Int { UserDefaults.standard.integer(forKey: unexportedDeleteDaysKey) }

    static let cullSnoozeKey = "SpektraLab.cullSnoozeUntil"

    /// A shot is "waiting" once it is this many days old without an export.
    static let cullReminderDays = 7

    /// Shots from SpektraLab's camera never exported, newest first; `olderThanDays` 0 means all.
    func unexportedShots(olderThanDays days: Int = 0) -> [LibraryPhoto] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        return library.filter { p in
            p.captured && p.exportedAt == nil && p.assetID == nil && !p.fileName.isEmpty
                && p.id != editingPhotoID && p.createdAt <= cutoff
        }
    }

    var cullReminder: (count: Int, bytes: Int64, soon: Int)? {
        _ = cullSnoozes
        if let until = UserDefaults.standard.object(forKey: Self.cullSnoozeKey) as? Date, until > Date() { return nil }
        // Shots are no longer exported as they are taken (they develop in the app), so "not exported" is every shot:
        // the banner speaks only when a week's shots take real room (1 GB), or some are about to be deleted.
        let waiting = unexportedShots(olderThanDays: Self.cullReminderDays)
        guard !waiting.isEmpty else { return nil }
        let days = Self.unexportedDeleteDays
        let soon = days > 0 ? unexportedShots(olderThanDays: days - 1).count : 0
        let bytes = negativeBytes(waiting)
        guard bytes >= 1_073_741_824 || soon > 0 else { return nil }
        return (waiting.count, bytes, soon)
    }

    func snoozeCullReminder() {
        UserDefaults.standard.set(Date().addingTimeInterval(7 * 86_400), forKey: Self.cullSnoozeKey)
        cullSnoozes += 1
    }
}
