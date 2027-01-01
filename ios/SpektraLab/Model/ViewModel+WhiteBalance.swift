//  ViewModel+WhiteBalance.swift — 白平衡: the eyedropper and the scene balance on the decoded frame. Split out of ViewModel+Editor.swift (2026-12-03).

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
    // MARK: - 白平衡 eyedropper (曝光 › 白平衡)


    /// Why the eyedropper cannot be used on this photo now, or nil.
    var neutralRefusal: String? {
        if recipe.noFilm == true { return String(localized: "无胶片时不能用：先选一款胶片。") }
        if edgeInTheWay { return String(localized: "正在收起片边，稍等再点。") }
        if frame == nil { return String(localized: "照片还在载入。") }
        return nil
    }

    /// A tap at `n` (normalised, top-left) of the picture shown: the frame there, already through the current
    /// balance, made grey on top of it.
    func pickNeutral(at n: CGPoint) {
        pickingNeutral = false
        if let why = neutralRefusal { neutralNote = why; return }
        guard let c = frame?.sample(at: n) else { neutralNote = String(localized: "请点在照片上。"); return }
        guard let g = SceneBalance.gains(neutralizing: c) else { neutralNote = String(localized: "这里太暗，看不出颜色：换一块亮一点的灰色或白色。"); return }
        let next = SceneBalance.combined(recipe.sceneBalance, g)
        edit { $0.sceneBalance = next }
        neutralNote = String(localized: "已校正：") + SceneBalance.describe(next)
    }

    /// Forget the copied look (the wall's banner ✕ and the photo menus' 清除).
    func clearClipboard() {
        clipboardRecipe = nil
        recipeSourcePhotoID = nil
        UserDefaults.standard.removeObject(forKey: Self.clipboardRecipeKey)
        UserDefaults.standard.removeObject(forKey: Self.clipboardRecipeSourceKey)
        libraryMessage = String(localized: "已清除复制的配方")
    }

    /// Apply the copied look to every selected photo and refresh each wall
    /// thumbnail. This is serial on purpose: one engine session is reused, so
    /// a hundred selected photos do not become a hundred GPU sessions.
    func pasteRecipe(to ids: Set<UUID>) async {
        guard let recipe = clipboardRecipe else {
            libraryMessage = String(localized: "先在一张照片上复制配方")
            return
        }
        await applyRecipe(recipe, to: ids, groups: clipboardGroups)
    }

    /// The copied look onto the photo open in the editor: an edit like any other, undone the same way.
    func pasteRecipeHere() {
        guard let recipe = clipboardRecipe, let photo = editingPhoto else { return }
        edit { $0 = look(recipe, on: $0, captured: photo.captured, groups: clipboardGroups) }
    }

    /// What `recipe` makes of a photo that has the look `own`.
    private func look(_ recipe: PhotoRecipe, on own: PhotoRecipe, captured: Bool, groups: Set<RecipeGroup>?) -> PhotoRecipe {
        var look = groups.map { normalized(RecipeGroup.merge(recipe, onto: own, groups: $0)) } ?? recipe
        look = look.keepingOwn(of: own)
        // A camera shot keeps its own exposure compensation (the viewfinder drag): it belongs to the shot, not the look.
        if captured {
            let key = FilmParam.exposureCompensation.key
            look.params[key] = own.params[key]
        }
        return look
    }

    /// Give these photos a look (a pasted or saved recipe) and refresh their thumbnails. `groups`: only those parts
    /// of it (a paste, 选择性复制); nil = the whole look (a saved recipe).
    func applyRecipe(_ recipe: PhotoRecipe, to ids: Set<UUID>, groups: Set<RecipeGroup>? = nil) async {
        let targets = library.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }
        // All of them have the look at once, whatever becomes of the app while they are developed.
        for target in targets {
            guard let index = library.firstIndex(where: { $0.id == target.id }) else { continue }
            library[index].recipe = look(recipe, on: target.recipe, captured: target.captured, groups: groups)
            library[index].isEdited = true
        }
        note(undeveloped: targets.map(\.id))
        saveLibraryManifest()
        var failed = 0
        for (offset, target) in targets.enumerated() {
            libraryBusy = String(localized: "正在粘贴配方 \(offset + 1)/\(targets.count)")
            guard let photo = library.first(where: { $0.id == target.id }) else { continue }
            do {
                let image = try await renderThumbnail(for: photo, recipe: photo.recipe)
                let saved = Result { try LibraryThumbnail.saveJPEG(image, to: thumbnailURL(for: target.id)) }
                // Looked up again: a photo coming in during the render (a share, a shot) moves every index.
                if let now = library.firstIndex(where: { $0.id == target.id }) { library[now].thumbnail = (try? saved.get()) ?? image }
                _ = try saved.get()
                note(undeveloped: [target.id], false)
            } catch {
                failed += 1
            }
            await Task.yield()
        }
        libraryBusy = nil
        libraryMessage = failed == 0
            ? String(localized: "已把配方套用到 \(targets.count) 张照片")
            : String(localized: "已套用 \(targets.count - failed) 张，\(failed) 张缩略图未更新")
    }

    /// Delete photos and their on-disk originals. The manifest is rewritten
    /// after the files are gone, so a crash mid-delete leaves either an entry
    /// with a missing file (skipped on next launch) or no entry at all.
    func deletePhotos(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let staying = library.filter { !ids.contains($0.id) } + trash.map(\.photo)
        for photo in library where ids.contains(photo.id) {
            removeFiles(of: photo, originalShared: Self.sharesOriginal(photo, with: staying))
        }
        forgetOnWall(ids)
        library.removeAll { ids.contains($0.id) }
        saveLibraryManifest()
        libraryMessage = String(localized: "已删除 \(ids.count) 张照片")
    }

    func clearLibraryMessage() {
        libraryMessage = nil
    }

    func developImportThumbnails() async {
        let ids = thumbnailsToDevelop
        thumbnailsToDevelop = []
        note(undeveloped: ids)
        for (i, id) in ids.enumerated() {
            guard let photo = library.first(where: { $0.id == id }) else { continue }
            // The engine's one session is the open photo's (files shared into the app meanwhile): once it is closed.
            guard editingPhotoID == nil, editor.openingPhotoID == nil else { queueDevelop(id); continue }
            libraryBusy = String(localized: "正在生成缩略图 \(i + 1)/\(ids.count)")
            await refreshThumbnail(for: id, recipe: photo.recipe)
        }
        libraryBusy = nil
    }

    func refreshThumbnail(for id: UUID, recipe: PhotoRecipe) async {
        guard let index = library.firstIndex(where: { $0.id == id }) else { return }
        let previousBusy = libraryBusy
        libraryBusy = String(localized: "正在更新缩略图…")
        defer { libraryBusy = previousBusy }
        let photo = library[index]
        guard let image = try? await renderThumbnail(for: photo, recipe: recipe), unchanged(photo) else { return }
        guard let current = library.firstIndex(where: { $0.id == id }) else { return }
        library[current].thumbnail = (try? LibraryThumbnail.saveJPEG(image, to: thumbnailURL(for: id))) ?? image
        note(undeveloped: [id], false)
        saveLibraryManifest()
    }

    /// The engine is free for the background's develops. They give way the moment a photo starts opening
    /// (`libraryBusy`): the editor waited behind a queue of 3072 px develops (the light table's) and spun for a long time.
    var engineIdle: Bool {
        editingPhotoID == nil && !exporting && !batchExporting && developPending == 0 && libraryBusy == nil
    }

    /// One photo developed at `longEdge` px through the engine with its look, crop and 后期: the light table's
    /// slide show. Nil while the editor or an export holds the engine.
    func slideImage(for id: UUID, longEdge: Int = 2048) async -> UIImage? {
        guard engineIdle, let photo = library.first(where: { $0.id == id }) else { return nil }
        return try? await renderThumbnail(for: photo, recipe: photo.recipe, longEdge: longEdge)
    }

    /// Render one wall-sized print through the real engine. `preview_long_edge` is set to the thumbnail size, so this is
    /// a lookup-sized render rather than a full live-tier one per photo. `longEdge` is the print's, a crop's too.
    func renderThumbnail(for photo: LibraryPhoto, recipe: PhotoRecipe, longEdge: Int = 900, timed: Bool = false) async throws -> UIImage {
        let t0 = CACurrentMediaTime()
        func lap(_ what: String) { if timed { NSLog("SpektraLab timing develop: %@ at %.0f ms", what, (CACurrentMediaTime() - t0) * 1000) } }
        guard let engine else { throw EngineError.failed(status: -1, message: String(localized: "引擎没有启动")) }
        editor.thumbnailRenders += 1
        defer { editor.thumbnailRenders -= 1 }
        let data = try await originalData(for: photo)
        let hintID = photo.typeIdentifier
        let photoCrop = photo.crop, aspect = photo.sourceAspect
        let hint = hintID.flatMap(UTType.init)
        let marks = watermarkShelf.resolved(recipe.watermarks)
        if recipe.noFilm == true {
            return try await Task.detached(priority: .userInitiated) {
                let edge = photoCrop?.sourceEdge(leaving: longEdge, aspect: aspect) ?? longEdge
                return try Self.finished(Self.plainPicture(data, maxLongEdge: edge, crop: photoCrop, space: Layer2Renderer.previewSpace,
                                                           typeHint: hint), recipe: recipe, marks: marks, longEdge: longEdge)
            }.value
        }
        let selection = recipe.overscanFormat, edged = recipe.filmBorderEnabled, pair = photo.pair != nil
        let orientation = FilmStripOrientation(rawValue: recipe.stripOrientation) ?? .automatic
        let (framed, sourceAspect) = try await Task.detached(priority: .userInitiated) {
            // What the crop leaves is as long as a whole photo's: only it is drawn. Repairs are placed on all of it, and
            // LibRaw draws no parts: the whole then, up to 4096.
            let wanted = max(1400, longEdge * 5 / 4)
            let edge = photoCrop?.sourceEdge(leaving: wanted, aspect: aspect) ?? wanted
            var cut: DecodedFrame
            if let photoCrop, !photoCrop.isIdentity, recipe.repairs == nil,
               let piece = try? ImageDecoder.decode(data: data, maxLongEdge: edge, typeHint: hint, part: { photoCrop.applied(to: $0) }) {
                cut = piece
            } else {
                cut = try ImageDecoder.decode(data: data, maxLongEdge: min(edge, max(wanted, 4096)), typeHint: hint)
                    .healed(recipe.repairs).applying(photoCrop)
            }
            cut = cut.balanced(recipe.sceneBalance)
            let aspect = CGFloat(cut.width) / CGFloat(max(cut.height, 1))
            let gate = FilmGateCatalog.resolve(selection: selection, imageAspect: aspect, pair: pair)
            return ((edged ? cut.centerCropped(toTargetAspect: orientation.targetAspect(for: gate, sourceAspect: aspect)) : cut)
                .burned(Watermark.film(marks)).exposedLocally(recipe.filmLocals), aspect)
        }.value
        lap("decoded \(framed.width)x\(framed.height)")
        var cameraEV = photo.cameraEV
        if cameraEV == nil, recipe.exposureMethod == "camera" {
            cameraEV = await Task.detached(priority: .userInitiated) {
                ImageDecoder.cameraExposureEV(data: data, typeHint: hintID.flatMap(UTType.init))
            }.value
            if let ev = cameraEV, let i = library.firstIndex(where: { $0.id == photo.id }) {
                library[i].cameraEV = ev
                saveLibraryManifest()
            }
        }
        var delta = recipe.engineDelta(filmName: filmName(for: recipe.filmStock),
                                       frameNumber: photo.frameNumber ?? 12,
                                       imageAspect: sourceAspect,
                                       pair: pair,
                                       stamp: recipe.dateBackEnabled ? await stamp(of: photo, data: data) : PhotoStamp(),
                                       cameraEV: cameraEV)
        delta[ParamDefaults.productDefaultsKey] = .bool(true)
        delta["preview_long_edge"] = .number(Double(longEdge))
        let openDelta = delta
        let place = recipe.placesAutomatically
        let bitmap = try await engine.perform {
            // A large develop leaves 460 MB of buffers in the pool; the next one makes them again in some 50 ms.
            defer { if longEdge > 900 { engine.trimPool() } }
            try framed.pixels.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else {
                    throw EngineError.failed(status: -1, message: String(localized: "解码结果为空"))
                }
                _ = try engine.open(pixels: EnginePixels(data: base,
                                                         width: framed.width,
                                                         height: framed.height),
                                    params: openDelta)
            }
            try engine.solve(placement: place)
            return try engine.renderBitmap(tier: "live", reprint: false)
        }
        lap("engine rendered")
        return try await Task.detached(priority: .userInitiated) {
            try Self.finished(bitmap.cgImage, recipe: recipe, marks: Watermark.finished(marks), longEdge: longEdge)
        }.value
    }

    /// A print of the wall's through 后期 and the marks laid over it.
    nonisolated private static func finished(_ print: CGImage, recipe: PhotoRecipe, marks: [(WatermarkPlacement, CGImage)],
                                             longEdge: Int) throws -> UIImage {
        var picture = print
        if recipe.finishActive, let layer2 = Layer2Renderer.shared {
            picture = try layer2.image(layer2.source(print), recipe.adjustments ?? Adjustments(),
                                       locals: recipe.finishLocals, space: Layer2Renderer.previewSpace)
        }
        picture = Watermark.composite(picture, marks)
        return longEdge > 900 ? UIImage(cgImage: picture) : LibraryThumbnail.downscale(picture)
    }

    /// Load an already-decoded frame: open a session and render the first
    /// preview.
    func loadFrame(_ decoded: DecodedFrame) async throws {
        guard let engine else { throw EngineError.failed(status: -1, message: String(localized: "引擎没有启动")) }
        frame = decoded
        editor.printScale = nil                 // the new frame's own, once it is drawn
        sourceSize = CGSize(width: decoded.width, height: decoded.height)

        // Open with the current stocks and parameters, so the first preview
        // already shows what the user chose.
        let openDelta = currentOpenDelta()

        // The pointer has to stay alive across the `open` call: the engine
        // borrows the pixels for the duration of that call and copies what it
        // keeps, so the buffer must not go out of scope before it returns.
        // Taking the address inside a closure and using it outside would
        // leave it dangling -- which reads as a frame of noise rather than
        // as a crash, and is much harder to find.
        let tOpen = CACurrentMediaTime()
        defer { NSLog("SpektraLab timing: engine open+solve+render %.0f ms", (CACurrentMediaTime() - tOpen) * 1000) }
        let reply = try await engine.perform {
            try decoded.pixels.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else {
                    throw EngineError.failed(status: -1, message: String(localized: "解码结果为空"))
                }
                return try engine.open(pixels: EnginePixels(
                    data: base,
                    width: decoded.width,
                    height: decoded.height), params: openDelta)
            }
        }

        NSLog("SpektraLab timing: engine open %.0f ms", (CACurrentMediaTime() - tOpen) * 1000)
        if let meta = reply.meta, let w = meta.width, let h = meta.height {
            sourceSize = CGSize(width: w, height: h)
        }

        // The solve must happen before the first render, or the print uses
        // default exposure and the highlights blow out — which looks like a
        // rendering bug and is not one.
        let place = currentRecipe.placesAutomatically
        try await engine.perform { try engine.solve(placement: place) }
        NSLog("SpektraLab timing: engine solved %.0f ms", (CACurrentMediaTime() - tOpen) * 1000)

        // A render still running is of the frame before: wait for it, or `renderNow` skips and the old picture stays.
        while renderInFlight { try? await Task.sleep(nanoseconds: 10_000_000) }
        await renderNow()
    }
}
