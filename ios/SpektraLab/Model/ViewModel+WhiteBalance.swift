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
        if filmBorderEnabled { return String(localized: "开着片边时不能用：先关掉片边，校正后再打开。") }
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

    // MARK: - 修复 (取景 › 修复, `Edit/Repair.swift`)

    /// The spot size for the next tap, a fraction of the shown picture's long edge.
    static let repairSizeKey = "SpektraLab.repairSize"
    var repairSize: Double {
        get { UserDefaults.standard.object(forKey: Self.repairSizeKey) as? Double ?? 0.015 }
        set { UserDefaults.standard.set(newValue, forKey: Self.repairSizeKey) }
    }

    var repairRefusal: String? {
        if recipe.noFilm == true { return String(localized: "无胶片时不能用：先选一款胶片。") }
        if filmBorderEnabled { return String(localized: "开着片边时不能用：先关掉片边，修好后再打开。") }
        if originalData == nil { return String(localized: "照片还在载入。") }
        if (recipe.repairs?.count ?? 0) >= Repairs.maxSpots { return String(localized: "已经到 \(Repairs.maxSpots) 个修复点了。") }
        return nil
    }

    /// A tap at `n` (normalised, top-left) of the picture shown: a spot there, its patch chosen on the whole photograph.
    func addRepair(at n: CGPoint) {
        if let why = repairRefusal { repairNote = why; pickingRepair = false; return }
        guard (0...1).contains(n.x), (0...1).contains(n.y), let data = originalData else { repairNote = String(localized: "请点在照片上。"); return }
        let hint = originalTypeHint, cache = editingPhotoID.map(previewFrameURL)
        let crop = self.crop ?? FrameCrop(), size = repairSize, others = recipe.repairs ?? []
        let generation = sourceGeneration
        Task {
            guard let spot = try? await Task.detached(priority: .userInitiated, operation: { () throws -> RepairSpot in
                let whole = try Self.previewFrame(data: data, typeHint: hint, cache: cache)
                let source = CGSize(width: whole.width, height: whole.height)
                let p = crop.sourcePoint(shown: n, source: source)
                let radius = size * crop.shownLongEdge(source: source) / Double(max(whole.width, whole.height))
                let spot = RepairSpot(centre: MaskPoint(Double(p.x), Double(p.y)), radius: radius)
                return Repairs.choosingShift(spot, others: others, on: whole)
            }).value, generation == sourceGeneration else { return }
            edit { $0.repairs = ($0.repairs ?? []) + [spot] }
            repairNote = String(localized: "已修复 \(recipe.repairs?.count ?? 0) 处") + (spot.shift == nil ? String(localized: "（附近没找到相似的地方，用周围的颜色填平）") : "")
        }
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

    /// Give these photos a look (a pasted or saved recipe) and refresh their thumbnails. `groups`: only those parts
    /// of it (a paste, 选择性复制); nil = the whole look (a saved recipe).
    func applyRecipe(_ recipe: PhotoRecipe, to ids: Set<UUID>, groups: Set<RecipeGroup>? = nil) async {
        let targets = library.filter {
            ids.contains($0.id) && $0.id != recipeSourcePhotoID
        }
        guard !targets.isEmpty else { return }
        libraryBusy = String(localized: "正在粘贴配方 0/\(targets.count)")
        var failed = 0
        for (offset, target) in targets.enumerated() {
            libraryBusy = String(localized: "正在粘贴配方 \(offset + 1)/\(targets.count)")
            guard let index = library.firstIndex(where: { $0.id == target.id }) else { continue }
            var look = groups.map { normalized(RecipeGroup.merge(recipe, onto: target.recipe, groups: $0)) } ?? recipe
            look.repairs = target.recipe.repairs
            // A camera shot keeps its own exposure compensation (the viewfinder drag): it belongs to the shot, not the look.
            if target.captured {
                let key = FilmParam.exposureCompensation.key
                look.params[key] = target.recipe.params[key]
            }
            library[index].recipe = look
            library[index].isEdited = true
            do {
                let image = try await renderThumbnail(for: library[index], recipe: look)
                // Looked up again: a photo coming in during the render (a share, a shot) moves every index.
                if let now = library.firstIndex(where: { $0.id == target.id }) { library[now].thumbnail = image }
                try LibraryThumbnail.saveJPEG(image, to: thumbnailURL(for: target.id))
            } catch {
                failed += 1
            }
            await Task.yield()
        }
        saveLibraryManifest()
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
        for (i, id) in ids.enumerated() {
            guard let photo = library.first(where: { $0.id == id }) else { continue }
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
        guard let image = try? await renderThumbnail(for: library[index], recipe: recipe) else { return }
        guard let current = library.firstIndex(where: { $0.id == id }) else { return }
        library[current].thumbnail = image
        try? LibraryThumbnail.saveJPEG(image, to: thumbnailURL(for: id))
        saveLibraryManifest()
    }

    /// Render one wall-sized print through the real engine. `preview_long_edge`
    /// is set to the thumbnail size, so this is a lookup-sized render rather
    /// than a full live-tier one per photo.
    /// One photo developed at `longEdge` px through the engine with its look, crop and 后期: the light table's
    /// slide show. Nil while the editor or an export holds the engine.
    func slideImage(for id: UUID, longEdge: Int = 2048) async -> UIImage? {
        // Background develops give way the moment a photo starts opening (`libraryBusy`): the editor waited behind
        // a queue of 3072 px develops (the light table's) and spun for a long time.
        guard editingPhotoID == nil, !exporting, !batchExporting, developPending == 0, libraryBusy == nil,
              let photo = library.first(where: { $0.id == id }) else { return nil }
        return try? await renderThumbnail(for: photo, recipe: photo.recipe, longEdge: longEdge)
    }

    func renderThumbnail(for photo: LibraryPhoto, recipe: PhotoRecipe, longEdge: Int = 900, timed: Bool = false) async throws -> UIImage {
        let t0 = CACurrentMediaTime()
        func lap(_ what: String) { if timed { NSLog("SpektraLab timing develop: %@ at %.0f ms", what, (CACurrentMediaTime() - t0) * 1000) } }
        guard let engine else { throw EngineError.failed(status: -1, message: String(localized: "引擎没有启动")) }
        editor.thumbnailRenders += 1
        defer { editor.thumbnailRenders -= 1 }
        let data = try await originalData(for: photo)
        let hintID = photo.typeIdentifier
        let photoCrop = photo.crop
        let sceneGains = recipe.sceneBalance, repairs = recipe.repairs
        if recipe.noFilm == true {
            var image = try await Task.detached(priority: .userInitiated) {
                try Self.plainPicture(data, maxLongEdge: longEdge, crop: photoCrop, space: Layer2Renderer.previewSpace,
                                      typeHint: hintID.flatMap(UTType.init))
            }.value
            if recipe.finishActive, let layer2 = Layer2Renderer.shared {
                image = try layer2.image(try layer2.source(image), recipe.adjustments ?? Adjustments(),
                                         locals: recipe.finishLocals, space: Layer2Renderer.previewSpace)
            }
            image = Watermark.composite(image, watermarkShelf.resolved(recipe.watermarks))
            return longEdge > 900 ? UIImage(cgImage: image) : LibraryThumbnail.downscale(image)
        }
        let decoded = try await Task.detached(priority: .userInitiated) {
            try ImageDecoder.decode(data: data,
                                    maxLongEdge: max(1400, longEdge * 5 / 4),
                                    typeHint: hintID.flatMap(UTType.init)).healed(repairs).applying(photoCrop).balanced(sceneGains)
        }.value
        lap("decoded \(decoded.width)x\(decoded.height)")
        let sourceAspect = photoCrop == nil ? CGFloat(photo.sourceAspect)
            : CGFloat(decoded.width) / CGFloat(max(decoded.height, 1))
        let gate = FilmGateCatalog.resolve(selection: recipe.overscanFormat,
                                           imageAspect: sourceAspect)
        let orientation = FilmStripOrientation(rawValue: recipe.stripOrientation) ?? .automatic
        let framed = (recipe.filmBorderEnabled
            ? decoded.centerCropped(toTargetAspect: orientation.targetAspect(for: gate,
                                                                            sourceAspect: sourceAspect))
            : decoded).burned(Watermark.film(watermarkShelf.resolved(recipe.watermarks))).exposedLocally(recipe.filmLocals)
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
                                       stamp: photo.createdAt,
                                       shootingData: "1/125  F2.8  ISO 400  50mm",
                                       cameraEV: cameraEV)
        delta[ParamDefaults.productDefaultsKey] = .bool(true)
        delta["preview_long_edge"] = .number(Double(longEdge))
        let openDelta = delta
        let place = recipe.placesAutomatically
        let bitmap = try await engine.perform {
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
        var picture = bitmap.cgImage
        if recipe.finishActive, let layer2 = Layer2Renderer.shared {
            picture = try layer2.image(try layer2.source(bitmap.cgImage), recipe.adjustments ?? Adjustments(),
                                       locals: recipe.finishLocals, space: Layer2Renderer.previewSpace)
        }
        picture = Watermark.composite(picture, Watermark.finished(watermarkShelf.resolved(recipe.watermarks)))
        return longEdge > 900 ? UIImage(cgImage: picture) : LibraryThumbnail.downscale(picture)
    }

    /// Load an already-decoded frame: open a session and render the first
    /// preview.
    func loadFrame(_ decoded: DecodedFrame) async throws {
        guard let engine else { throw EngineError.failed(status: -1, message: String(localized: "引擎没有启动")) }
        frame = decoded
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
