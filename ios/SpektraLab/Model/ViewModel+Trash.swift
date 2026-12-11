//  ViewModel+Trash.swift — 最近删除 for 底片 (2026-12-06). A delete from the wall, the camera or 挑片 moves the photo
//  here: off the wall, its original, thumbnail and look kept (develop caches dropped), for `keepDays`, then gone.
//  Kept in `<library>/trash.json` (manifest rows + when), so library.json is as it always was. Automatic cleanups
//  (expired negatives, photos deleted in Photos, old migrations) still delete outright.

import Foundation
import UIKit

/// A photo in 最近删除, and when it went there.
struct TrashedPhoto: Identifiable {
    var photo: LibraryPhoto
    var deletedAt: Date
    var id: UUID { photo.id }
}

private struct TrashEntry: Codable {
    var entry: LibraryManifestEntry
    var deletedAt: Date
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
            // Kept aside, as library.json is: the next save would write an empty trash over it.
            try? FileManager.default.copyItem(at: trashURL, to: libraryRoot.appendingPathComponent("trash-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
            return
        }
        trash = rows.map { TrashedPhoto(photo: libraryPhoto(from: $0.entry), deletedAt: $0.deletedAt) }
            .sorted { $0.deletedAt > $1.deletedAt }
        let cutoff = Date().addingTimeInterval(-Double(Self.trashKeepDays) * 86_400)
        let expired = Set(trash.filter { $0.deletedAt < cutoff }.map(\.id))
        if !expired.isEmpty { purgeTrash(expired) }
    }

    func saveTrash() {
        let rows = trash.map { TrashEntry(entry: Self.manifestEntry($0.photo), deletedAt: $0.deletedAt) }
        guard let data = try? JSONEncoder().encode(rows) else { return }
        try? data.write(to: trashURL, options: .atomic)
    }

    /// Take photos off the wall into 最近删除. The trash is written before the manifest: a crash between them leaves
    /// a photo in both (restorable), never in neither.
    func trashPhotos(_ ids: Set<UUID>) {
        let moving = library.filter { ids.contains($0.id) }
        guard !moving.isEmpty else { return }
        let now = Date()
        trash.insert(contentsOf: moving.map { TrashedPhoto(photo: $0, deletedAt: now) }, at: 0)
        saveTrash()
        for p in moving {
            try? FileManager.default.removeItem(at: largeDevelopURL(for: p.id))
            try? FileManager.default.removeItem(at: previewFrameURL(for: p.id))
        }
        forgetOnWall(ids)
        library.removeAll { ids.contains($0.id) }
        saveLibraryManifest()
        libraryMessage = String(localized: "已移到“最近删除” \(moving.count) 张，\(Self.trashKeepDays) 天内可恢复")
    }

    /// Back onto the wall, where their dates put them.
    func restoreFromTrash(_ ids: Set<UUID>) {
        let back = trash.filter { ids.contains($0.id) }.map(\.photo)
        guard !back.isEmpty else { return }
        library.append(contentsOf: back.filter { p in !library.contains { $0.id == p.id } })
        library.sort { $0.createdAt > $1.createdAt }
        saveLibraryManifest()
        trash.removeAll { ids.contains($0.id) }
        saveTrash()
        libraryMessage = String(localized: "已恢复 \(back.count) 张")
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
