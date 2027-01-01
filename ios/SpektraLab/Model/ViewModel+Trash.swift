//  ViewModel+Trash.swift — 最近删除 for 底片 (2026-12-06). A delete from the wall, the camera or 挑片 moves the photo
//  here: off the wall, its original, thumbnail and look kept (develop caches dropped), for `keepDays`, then gone.
//  Kept in `<library>/trash.json` (manifest rows + when), so library.json is as it always was. Photos deleted in
//  Photos come here too, and since 2027-01-01 the shots the automatic cleaning takes off the wall (`pruneExpiredNegatives`).

import Foundation
import UIKit

/// A photo in 最近删除, and when it went there.
struct TrashedPhoto: Identifiable {
    var photo: LibraryPhoto
    var deletedAt: Date
    /// It left Photos (deleted or hidden there), nobody deleted it here: it comes back when its original does.
    var vanished = false
    var id: UUID { photo.id }
}

private struct TrashEntry: Codable {
    var entry: LibraryManifestEntry
    var deletedAt: Date
    var vanished: Bool?
}

extension ViewModel {
    static let trashKeepDays = 30

    private var trashURL: URL { libraryRoot.appendingPathComponent("trash.json") }

    /// Days before a trashed photo goes for good (at least 1 shown while any time is left).
    func daysLeft(_ item: TrashedPhoto) -> Int {
        let left = item.deletedAt.addingTimeInterval(Double(Self.trashKeepDays) * 86_400).timeIntervalSinceNow
        return max(1, Int((left / 86_400).rounded(.up)))
    }

    func loadTrash() {
        trash = []
        guard let data = try? Data(contentsOf: trashURL) else { return }
        guard let rows = try? JSONDecoder().decode([TrashEntry].self, from: data) else {
            trashURL.keepAside()
            return
        }
        trash = zip(libraryPhotos(from: rows.map(\.entry)), rows).map { TrashedPhoto(photo: $0, deletedAt: $1.deletedAt, vanished: $1.vanished ?? false) }
            .sorted { $0.deletedAt > $1.deletedAt }
    }

    /// The photos whose days are over go for good. Only once the wall is read: a version still there may use the same
    /// original, and with the wall empty it was deleted under it.
    func purgeExpiredTrash() {
        let cutoff = Date().addingTimeInterval(-Double(Self.trashKeepDays) * 86_400)
        purgeTrash(Set(trash.filter { $0.deletedAt < cutoff }.map(\.id)))
    }

    @discardableResult
    func saveTrash() -> Bool {
        store(trash.map { TrashEntry(entry: Self.manifestEntry($0.photo), deletedAt: $0.deletedAt, vanished: $0.vanished ? true : nil) }, at: trashURL)
    }

    /// Take photos off the wall into 最近删除. The trash is written before the manifest: a crash between them leaves
    /// a photo in both (restorable), never in neither.
    @discardableResult
    func trashPhotos(_ ids: Set<UUID>, vanished: Bool = false) -> Bool {
        let moving = library.filter { ids.contains($0.id) }
        guard !moving.isEmpty else { return false }
        let now = Date()
        trash.insert(contentsOf: moving.map { TrashedPhoto(photo: $0, deletedAt: now, vanished: vanished) }, at: 0)
        guard saveTrash() else {                // off the wall it would be in neither list
            trash.removeFirst(moving.count)
            sayUnsaved()
            return false
        }
        for p in moving {
            try? FileManager.default.removeItem(at: largeDevelopURL(for: p.id))
            try? FileManager.default.removeItem(at: previewFrameURL(for: p.id))
        }
        forgetOnWall(ids)
        library.removeAll { ids.contains($0.id) }
        saveLibraryManifest()
        libraryMessage = vanished
            ? String(localized: "\(moving.count) 张在“照片”里删除或隐藏了，已移到“最近删除”。\(Self.trashKeepDays) 天内在“照片”里恢复，它们会自动回来")
            : String(localized: "已移到“最近删除” \(moving.count) 张，\(Self.trashKeepDays) 天内可恢复")
        return true
    }

    /// Back onto the wall, where their dates put them. One whose original is gone from Photos stays: on the wall it would
    /// not open, and `pruneDeletedAssets` would bring it back here.
    func restoreFromTrash(_ ids: Set<UUID>) {
        let wanted = trash.filter { ids.contains($0.id) }.map(\.photo), gone = vanished(wanted)
        var back = wanted.filter { !gone.contains($0.id) }
        for i in back.indices { back[i].spared = true }     // wanted: the next cleaning would take it again
        let missing = String(localized: "\(gone.count) 张的原片在“照片”里删除或隐藏了，先到那里恢复")
        guard !back.isEmpty else {
            if !gone.isEmpty { libraryMessage = missing }
            return
        }
        let before = library
        library.append(contentsOf: back.filter { p in !library.contains { $0.id == p.id } })
        library.sort { $0.createdAt > $1.createdAt }
        guard saveLibraryManifest() else {
            library = before
            sayUnsaved()
            return
        }
        trash.removeAll { ids.contains($0.id) && !gone.contains($0.id) }
        saveTrash()
        libraryMessage = String(localized: "已恢复 \(back.count) 张") + (gone.isEmpty ? "" : String(localized: "，") + missing)
    }

    /// Delete for good: their files, then the rows.
    func purgeTrash(_ ids: Set<UUID>) {
        let going = trash.filter { ids.contains($0.id) }
        guard !going.isEmpty else { return }
        let staying = library + trash.filter { !ids.contains($0.id) }.map(\.photo)
        for item in going where !library.contains(where: { $0.id == item.id }) {
            removeFiles(of: item.photo, originalShared: Self.sharesOriginal(item.photo, with: staying))
        }
        trash.removeAll { ids.contains($0.id) }
        saveTrash()
    }

    /// Whether another photo (a 虚拟副本) still reads this photo's original file.
    static func sharesOriginal(_ photo: LibraryPhoto, with others: [LibraryPhoto]) -> Bool {
        !photo.fileName.isEmpty && others.contains { $0.id != photo.id && $0.assetID == nil && $0.fileName == photo.fileName }
    }

    /// A photo's files in the library folder (a linked photo's original stays in Photos; a shared one stays for its
    /// other versions).
    func removeFiles(of photo: LibraryPhoto, originalShared: Bool = false) {
        if photo.assetID == nil, !photo.fileName.isEmpty, !originalShared {
            try? FileManager.default.removeItem(at: originalURL(for: photo))
        }
        try? FileManager.default.removeItem(at: thumbnailURL(for: photo.id))
        try? FileManager.default.removeItem(at: largeDevelopURL(for: photo.id))
        try? FileManager.default.removeItem(at: previewFrameURL(for: photo.id))
        try? FileManager.default.removeItem(at: historyURL(for: photo.id))
        if lightTableScale(photo.id) != 1 { resetLightTableScales([photo.id]) }   // its pinch scale on the light table
    }

    /// The editor and the clipboard let go of photos leaving the wall.
    func forgetOnWall(_ ids: Set<UUID>) {
        if let editing = editingPhotoID, ids.contains(editing) {
            editingPhotoID = nil
            editingBaseRecipe = nil
        }
        if let source = recipeSourcePhotoID, ids.contains(source) {
            recipeSourcePhotoID = nil
            UserDefaults.standard.removeObject(forKey: Self.clipboardRecipeSourceKey)
        }
    }
}

// MARK: - 虚拟副本

extension ViewModel {
    /// A new version of a photo (upstream's New / Clone Variant): the same original file or Photos asset, its own look,
    /// crop and develops, beside it on the wall. `clone` starts from its look and crop; otherwise from a new photo's.
    @discardableResult
    func makeVariant(of id: UUID, clone: Bool) -> UUID? {
        guard let source = library.first(where: { $0.id == id }) else { return nil }
        let newID = UUID()
        let copy = LibraryPhoto(id: newID, name: source.name, fileName: source.fileName, typeIdentifier: source.typeIdentifier,
                            pixelWidth: source.pixelWidth, pixelHeight: source.pixelHeight, sourceAspect: source.sourceAspect,
                            createdAt: source.createdAt.addingTimeInterval(0.001),
                            recipe: clone ? source.recipe : newPhotoRecipe,
                            crop: clone ? source.crop : nil, pair: source.pair, double: source.double,
                            captured: source.captured, frameNumber: source.frameNumber, assetID: source.assetID,
                            capturedAt: source.capturedAt, importedFrom: source.importedFrom, cameraEV: source.cameraEV,
                            variantOf: source.variantOf ?? source.id,
                            isEdited: clone ? source.isEdited : false, thumbnail: source.thumbnail)
        try? FileManager.default.copyItem(at: thumbnailURL(for: id), to: thumbnailURL(for: newID))
        guard let at = library.firstIndex(where: { $0.id == id }) else { return nil }
        library.insert(copy, at: at + 1)
        saveLibraryManifest()
        if !clone { queueDevelop(newID) }     // its own look's thumbnail
        let n = library.filter { ($0.variantOf ?? $0.id) == (source.variantOf ?? source.id) }.count
        libraryMessage = String(localized: "已建立副本（共 \(n) 个版本）")
        return newID
    }
}
