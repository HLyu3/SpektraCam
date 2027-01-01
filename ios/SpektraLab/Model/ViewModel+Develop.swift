//  ViewModel+Develop.swift — developing camera shots as they are taken (the serial develop queue). Split out of ViewModel+Library.swift (2026-12-03).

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
    // MARK: - developing shots as they are taken

    /// What these library photos have in Photos: a linked original (a 无胶卷 shot, a photo read in place) and the
    /// print last exported (auto-develop included).
    func photosAssets(of ids: Set<UUID>) -> [String] {
        library.filter { ids.contains($0.id) }.flatMap { [$0.assetID, $0.exportedAssetID].compactMap { $0 } }
    }

    /// Only the prints these photos exported to Photos (the originals stay).
    func printAssets(of ids: Set<UUID>) -> [String] {
        library.filter { ids.contains($0.id) }.compactMap(\.exportedAssetID)
    }

    /// Deletes pictures from Photos (iOS asks first; they go to Recently Deleted for 30 days); the library
    /// entries that only pointed at them go to 最近删除, for as long. False when refused, or nothing was found.
    @discardableResult
    func deleteFromPhotos(_ assetIDs: [String]) async -> Bool {
        guard !assetIDs.isEmpty, await PhotoAssets.authorize() else {
            libraryMessage = String(localized: "没有相册权限，无法删除“照片”里的照片")
            return false
        }
        // Off the main actor: Photos runs the change block on its own queue, and a block made here inherited the
        // main actor's isolation — Swift's executor check stopped the app the moment Photos ran it.
        let count = await PhotoLibrary.deleteAssets(assetIDs)
        guard count > 0 else {
            if count == 0 { libraryMessage = String(localized: "“照片”里已经没有这些照片了") }
            return false        // none found, or the person said no in iOS's own prompt
        }
        let gone = Set(assetIDs)
        trashPhotos(Set(library.filter { $0.assetID.map(gone.contains) ?? false }.map(\.id)), vanished: true)
        for i in library.indices where library[i].exportedAssetID.map(gone.contains) ?? false {
            library[i].exportedAssetID = nil
        }
        saveLibraryManifest()
        libraryMessage = String(localized: "已从“照片”删除 \(count) 张")
        return true
    }

    /// Several system photos linked at once, in the order given (for paste, pair and copy).
    func linkAssets(_ ids: [String]) async -> [UUID] {
        var out: [UUID] = []
        for id in ids { if let linked = await linkAsset(id) { out.append(linked) } }
        return out
    }

    func originalURL(for photo: LibraryPhoto) -> URL {
        libraryRoot.appendingPathComponent(photo.fileName)
    }

    /// A film's or a paper's display name (callers pass either: a roll's paper went through here and showed its id).
    func filmName(for stock: String) -> String {
        if stock.isEmpty { return String(localized: "无胶片") }
        return catalog.stock(stock)?.name ?? stock        // held-back stocks too: photos keep them
    }

    /// A film's name for a small tile: the maker dropped, two words at most ("Kodak Portra 400" → "Portra 400").
    func shortFilmName(for stock: String) -> String {
        var name = filmName(for: stock)
        for maker in ["Kodak ", "Fujifilm ", "Fuji ", "Ilford ", "CineStill ", "Agfa ", "Lomography ", "Harman ", "Polaroid "]
        where name.hasPrefix(maker) { name.removeFirst(maker.count) }
        return name.split(separator: " ").prefix(2).joined(separator: " ")
    }

    func prepareLibraryRoot() {
        let root = libraryRoot
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = root
        try? mutable.setResourceValues(values)
    }

    func loadLibrary() {
        prepareLibraryRoot()
        loadTrash()
        loadClips()
        let url = libraryRoot.appendingPathComponent("library.json")
        guard let data = try? Data(contentsOf: url) else { return }
        guard let entries = try? JSONDecoder().decode([LibraryManifestEntry].self, from: data) else {
            url.keepAside()
            return
        }
        library = libraryPhotos(from: entries).sorted { $0.createdAt > $1.createdAt }
        purgeExpiredTrash()
        adoptLegacyImportList()
    }

    /// Before 2.1.x "imported before" was a list of its own, kept after a delete. Its entries go onto the photos
    /// still here (an imported copy whose name matches); the rest were deleted and may come in again.
    func adoptLegacyImportList() {
        guard let legacy = UserDefaults.standard.stringArray(forKey: Self.importedSourcesKey) else { return }
        for key in legacy {
            let file = String(key.split(separator: "|", maxSplits: 1).first ?? "")
            let stem = (file as NSString).deletingPathExtension
            if let i = library.firstIndex(where: { $0.importedFrom == nil && !$0.fileName.isEmpty && !$0.captured && $0.name == stem }) {
                library[i].importedFrom = key
            }
        }
        UserDefaults.standard.removeObject(forKey: Self.importedSourcesKey)
        saveLibraryManifest()
    }

    /// Reads each photo's shooting date once and keeps it in the manifest (the wall sorts by it):
    /// the Photos asset's date, the original's EXIF, else when it joined the library.
    func fillCaptureDates() async {
        // Before 2.1.x a 无胶卷 shot was also linked into 底片 (linked + captured: nothing else makes those). It lives
        // in Photos only now: drop the untouched entries (Photos keeps the picture); edited ones keep their look.
        // shortcut: one-time cleanup; drop once no old library is left.
        if editingPhotoID == nil {
            let plain = Set(library.filter { $0.captured && $0.assetID != nil && !$0.isEdited }.map(\.id))
            if !plain.isEmpty { deletePhotos(plain) }
        }
        // Before 2.1.x an import started on Portra 400 while its thumbnail showed the original: untouched ones
        // become 无胶片 once (exported or pairs keep their film).
        let importsKey = "SpektraLab.importsNoFilmDone"
        if editingPhotoID == nil, !UserDefaults.standard.bool(forKey: importsKey) {
            for i in library.indices where !library[i].captured && !library[i].isEdited && library[i].exportedAt == nil
                && library[i].pair == nil && library[i].recipe.noFilm == nil {
                library[i].recipe.noFilm = true
            }
            saveLibraryManifest()
            UserDefaults.standard.set(true, forKey: importsKey)
        }
        // 2.1.0 build 7–8: a roll's look inherited the new-photo 无胶片 flag, so shots on a film roll were kept as
        // 无胶片. Untouched ones get their roll's film back (once) and a developed thumbnail.
        let rollKey = "SpektraLab.rollNoFilmFixed"
        if editingPhotoID == nil, !UserDefaults.standard.bool(forKey: rollKey) {
            for i in library.indices where library[i].captured && library[i].assetID == nil
                && !library[i].isEdited && library[i].recipe.noFilm == true {
                library[i].recipe.noFilm = nil
                thumbnailsToDevelop.append(library[i].id)
            }
            saveLibraryManifest()
            UserDefaults.standard.set(true, forKey: rollKey)
            if !thumbnailsToDevelop.isEmpty { await developImportThumbnails() }
        }
        // 2026-11-17 builds gave imports 相机测光 too; the owner wants it for camera shots only. Untouched ones
        // go back to the engine's meter, once.
        let importsMeterKey = "SpektraLab.importsEngineMeterFixed"
        if editingPhotoID == nil, !UserDefaults.standard.bool(forKey: importsMeterKey) {
            for i in library.indices where !library[i].captured && !library[i].isEdited
                && library[i].recipe.exposureMethod == PhotoRecipe.newPhotoMeter {
                library[i].recipe.exposureMethod = nil
            }
            saveLibraryManifest()
            UserDefaults.standard.set(true, forKey: importsMeterKey)
        }
        // 2026-11-17 (later): camera shots meter as the Mac does too; untouched ones that took 相机测光 go back to the
        // engine's meter, once (their thumbnails follow when they are next developed).
        // And then 保高光 for camera shots (the owner's choice): untouched shots on 相机 or the default go to it, once.
        let shotsMeterKey = "SpektraLab.shotsProtectHighlights"
        if editingPhotoID == nil, !UserDefaults.standard.bool(forKey: shotsMeterKey) {
            for i in library.indices where library[i].captured && !library[i].isEdited
                && [nil, PhotoRecipe.newPhotoMeter].contains(library[i].recipe.exposureMethod) {
                library[i].recipe.exposureMethod = PhotoRecipe.shotMeter
            }
            saveLibraryManifest()
            UserDefaults.standard.set(true, forKey: shotsMeterKey)
        }
        // Up to 2.2.4 an imported RAW's size was iOS's reading, for many makers the embedded preview's
        // (`ExportWriter.pixelSize`): a pair or double exposure was made that small. Read again, once.
        let sizesKey = "SpektraLab.rawSizesRead"
        if !UserDefaults.standard.bool(forKey: sizesKey) {
            var sizes: [UUID: (width: Int, height: Int)] = [:]
            for p in library where p.isRAW && p.assetID == nil && p.pair == nil && p.double == nil {
                let url = originalURL(for: p)
                sizes[p.id] = await Task.detached(priority: .utility) {
                    (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { ExportWriter.pixelSize(of: $0) }
                }.value
            }
            for i in library.indices { if let s = sizes[library[i].id] { (library[i].pixelWidth, library[i].pixelHeight) = s } }
            saveLibraryManifest()
            UserDefaults.standard.set(true, forKey: sizesKey)
        }
        let missing = library.filter { $0.capturedAt.map { !Self.isPossible($0) } ?? true }
        guard !missing.isEmpty else { return }
        var found: [UUID: Date] = [:]
        for p in missing {
            if let id = p.assetID {
                found[p.id] = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject?.creationDate ?? p.createdAt
            } else if p.captured || p.pair != nil || p.double != nil || p.fileName.isEmpty {
                found[p.id] = p.createdAt
            } else {
                let url = originalURL(for: p)
                found[p.id] = await Task.detached(priority: .utility) { Self.exifDate(url) }.value ?? p.createdAt
            }
        }
        for i in library.indices { if let d = found[library[i].id] { library[i].capturedAt = d } }
        saveLibraryManifest()
    }

    /// EXIF DateTimeOriginal (TIFF DateTime as a fallback), read from the header only.
    nonisolated static func exifDate(_ url: URL) -> Date? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        return exifDate(in: props)
    }

    nonisolated static func exifDate(in props: [CFString: Any]) -> Date? {
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return [exif?[kCGImagePropertyExifDateTimeOriginal], tiff?[kCGImagePropertyTIFFDateTime]].lazy
            .compactMap { ($0 as? String).flatMap(f.date(from:)) }.first(where: isPossible)
    }

    /// A RAW with no date in it (a Leaf's) reads as the year 2106. A day's grace for a camera set to another time zone.
    nonisolated static func isPossible(_ taken: Date) -> Bool { taken < Date(timeIntervalSinceNow: 86_400) }

    /// Manifest rows as wall photos. Their pictures are opened side by side: one after another took most of the launch of
    /// a large library.
    func libraryPhotos(from entries: [LibraryManifestEntry]) -> [LibraryPhoto] {
        let paths = entries.map { thumbnailURL(for: $0.id).path }
        // A lost thumbnail must not drop the row (the next save would forget the photo): a placeholder stands in.
        var pictures = [UIImage](repeating: LibraryThumbnail.placeholder, count: paths.count)
        pictures.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let buffer = buffer             // each its own slot
            DispatchQueue.concurrentPerform(iterations: paths.count) { i in
                if let picture = UIImage(contentsOfFile: paths[i]) { buffer[i] = picture }
            }
        }
        return zip(entries, pictures).map { Self.libraryPhoto(from: $0, thumbnail: $1) }
    }

    private static func libraryPhoto(from entry: LibraryManifestEntry, thumbnail: UIImage) -> LibraryPhoto {
        LibraryPhoto(id: entry.id,
                     name: entry.name,
                     fileName: entry.fileName,
                     typeIdentifier: entry.typeIdentifier,
                     pixelWidth: entry.pixelWidth,
                     pixelHeight: entry.pixelHeight,
                     sourceAspect: entry.sourceAspect,
                     createdAt: entry.createdAt,
                     recipe: entry.recipe,
                     crop: entry.crop,
                     pair: entry.pair,
                     double: entry.double,
                     favorite: entry.favorite ?? false,
                     rating: min(max(entry.rating ?? 0, 0), 5),
                     captured: entry.captured ?? false,
                     frameNumber: entry.frameNumber,
                     assetID: entry.assetID,
                     exportedAt: entry.exportedAt,
                     capturedAt: entry.capturedAt,
                     importedFrom: entry.importedFrom,
                     cameraEV: entry.cameraEV,
                     exportedAssetID: entry.exportedAssetID,
                     exportedLook: entry.exportedLook,
                     variantOf: entry.variantOf,
                     spared: entry.spared ?? false,
                     isEdited: entry.isEdited,
                     thumbnail: thumbnail)
    }

    /// A wall photo as its manifest row.
    static func manifestEntry(_ photo: LibraryPhoto) -> LibraryManifestEntry {
        LibraryManifestEntry(id: photo.id,
                             name: photo.name,
                             fileName: photo.fileName,
                             typeIdentifier: photo.typeIdentifier,
                             pixelWidth: photo.pixelWidth,
                             pixelHeight: photo.pixelHeight,
                             sourceAspect: photo.sourceAspect,
                             createdAt: photo.createdAt,
                             recipe: photo.recipe,
                             crop: photo.crop,
                             pair: photo.pair,
                             double: photo.double,
                             favorite: photo.favorite ? true : nil,
                             rating: photo.rating > 0 ? photo.rating : nil,
                             captured: photo.captured ? true : nil,
                             frameNumber: photo.frameNumber,
                             assetID: photo.assetID,
                             exportedAt: photo.exportedAt,
                             capturedAt: photo.capturedAt,
                             importedFrom: photo.importedFrom,
                             cameraEV: photo.cameraEV,
                             exportedAssetID: photo.exportedAssetID,
                             exportedLook: photo.exportedLook,
                             variantOf: photo.variantOf,
                             spared: photo.spared ? true : nil,
                             isEdited: photo.isEdited)
    }

    @discardableResult
    func saveLibraryManifest() -> Bool {
        store(library.map(Self.manifestEntry), at: libraryRoot.appendingPathComponent("library.json"))
    }

    /// Writes one of the library's lists. One that does not go through (a full phone) is said once — and at every act it
    /// stops (`trashPhotos`) — and written again when the app comes back (`sceneBecameActive`).
    @discardableResult
    func store(_ list: some Encodable, at url: URL) -> Bool {
        prepareLibraryRoot()
        do {
            try JSONEncoder().encode(list).write(to: url, options: .atomic)
            unsaved = nil
            return true
        } catch {
            NSLog("SpektraLab library: %@ not saved — %@", url.lastPathComponent, error.localizedDescription)
            let first = unsaved == nil
            unsaved = error.localizedDescription
            if first { sayUnsaved() }
            return false
        }
    }

    /// On whatever page is in front: SwiftUI's alert, on the root, closed the viewer or the sheet over it.
    func sayUnsaved() {
        guard let unsaved else { return }
        let alert = UIAlertController(title: String(localized: "照片库没有存上"),
                                      message: String(localized: "\(unsaved)\n先不要关掉 App，腾出一些空间再回来，会自动再存一次。"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "好"), style: .default))
        Task {
            try? await Task.sleep(for: .milliseconds(600))      // a page just closing would swallow it
            if let top = ShareController.top, (top as? UIAlertController)?.title != alert.title { top.present(alert, animated: true) }
        }
    }

    func loadClipboardRecipe() {
        guard let data = UserDefaults.standard.data(forKey: Self.clipboardRecipeKey),
              let recipe = try? JSONDecoder().decode(PhotoRecipe.self, from: data)
        else { return }
        clipboardRecipe = recipe
        if let raw = UserDefaults.standard.string(forKey: Self.clipboardRecipeSourceKey),
           let id = UUID(uuidString: raw),
           library.contains(where: { $0.id == id }) {
            recipeSourcePhotoID = id
        }
    }

    func saveClipboardRecipe(_ recipe: PhotoRecipe) {
        UserDefaults.standard.set(try? JSONEncoder().encode(recipe),
                                  forKey: Self.clipboardRecipeKey)
        if let recipeSourcePhotoID {
            UserDefaults.standard.set(recipeSourcePhotoID.uuidString,
                                      forKey: Self.clipboardRecipeSourceKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.clipboardRecipeSourceKey)
        }
    }
}
