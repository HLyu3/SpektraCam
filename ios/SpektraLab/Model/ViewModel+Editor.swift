//  ViewModel+Editor.swift — the open photo's look (`edit { }`, normalise, respond). Its white balance, parameters, render loop and
//  history are `ViewModel+WhiteBalance/+Parameters/+Render/+History.swift`.
//  Stored state stays in `ViewModel.swift` and its stores (extensions cannot hold it).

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
    // MARK: - the look (single source of truth)

    /// Change the look. Ignored while an export holds the engine.
    func edit(_ change: (inout PhotoRecipe) -> Void) {
        guard !exporting else { return }
        var next = recipe
        change(&next)
        next = normalized(next)
        guard next != recipe else { return }
        let before = recipe
        recipe = next
        respond(from: before, to: next)
    }

    /// The cheapest work that brings the canvas to the new look.
    func respond(from a: PhotoRecipe, to b: PhotoRecipe) {
        if a.noFilm != b.noFilm || a.sceneBalance != b.sceneBalance || a.repairs != b.repairs
            || (b.noFilm != true && a.filmLocals != b.filmLocals) {
            reloadPreviewForFilmEffect()     // the film edge may have gone with it: decode the frame again
            return
        }
        if a.filmStock != b.filmStock || a.printStock != b.printStock {
            reopenAndRender()
            return
        }
        let gateMoved = a.filmBorderEnabled != b.filmBorderEnabled
            || (b.filmBorderEnabled && (a.overscanFormat != b.overscanFormat || a.stripOrientation != b.stripOrientation))
        if gateMoved {
            reloadPreviewForFilmEffect()
            return
        }
        var onlyMarks = a
        onlyMarks.watermarks = b.watermarks
        if onlyMarks == b {
            // 成片 marks are drawn over the canvas (`WatermarkOverlay`); 底片 ones are in the scene: develop it again.
            let film = { (r: PhotoRecipe) in (r.watermarks ?? []).filter(\.onFilm) }
            if film(a) != film(b), b.noFilm != true { reloadPreviewForFilmEffect() }
            return
        }
        var onlyHDR = a
        onlyHDR.hdr = b.hdr
        if onlyHDR == b {
            // A slide's HDR changes its develop (the stretch): render again; the render refreshes the HDR.
            if catalog.stock(b.filmStock)?.type == .positive { paramsDirty = true; scheduleRender() } else { refreshHDR() }
            return
        }
        var onlyFinish = a
        onlyFinish.adjustments = b.adjustments
        onlyFinish.localAdjustments = b.localAdjustments
        onlyFinish.hdr = b.hdr
        if onlyFinish == b {
            runLayer2()
            refreshHDR()
            return
        }
        paramsDirty = true
        scheduleRender()
    }

    /// One spelling for every look: defaults stored as nil (so undo and "edited" compare equal looks
    /// as equal), and the stock and gate rules held.
    func normalized(_ input: PhotoRecipe) -> PhotoRecipe {
        var r = input
        r.params = r.normalizedParams
        if !films.isEmpty, !films.contains(where: { $0.id == r.filmStock }) { r.filmStock = StockCatalog.defaultFilm }
        if !papers.isEmpty, !papers.contains(where: { $0.id == r.printStock }) { r.printStock = StockCatalog.defaultPaper }
        // A black-and-white film prints on its silver paper, a colour one on colour paper.
        if !catalog.canPrint(film: r.filmStock, on: r.printStock), let own = catalog.ownPaper(of: r.filmStock) {
            r.printStock = own
        }
        if r.overscanFormat != FilmGateCatalog.automaticID, FilmGateCatalog.gate(id: r.overscanFormat) == nil {
            r.overscanFormat = FilmGateCatalog.automaticID
        }
        let gate = FilmGateCatalog.resolve(selection: r.overscanFormat, imageAspect: naturalAspect)
        if gate.isSquare { r.stripOrientation = FilmStripOrientation.automatic.rawValue }
        if !gate.supportsDateBack {
            r.dateBackEnabled = false
            r.dateBackPlacement = DateBackPlacement.frame.rawValue
        }
        if !r.filmBorderEnabled, r.dateBackPlacement == DateBackPlacement.rebate.rawValue {
            r.dateBackPlacement = DateBackPlacement.frame.rawValue
        }
        if r.adjustments?.isNeutral == true { r.adjustments = nil }
        if r.paperGrade == PaperGrade.standard { r.paperGrade = nil }
        if r.edgeText?.isEmpty == true { r.edgeText = nil }
        if r.antihalationRemoved == false { r.antihalationRemoved = nil }
        // 均衡 chosen stays "balanced": nil means an older photo that never chose (it develops balanced, but a new
        // photo inheriting "上次使用" takes 保高光 from it, not 均衡 — `newPhotoRecipe`).
        if r.lensFilter?.isEmpty == true { r.lensFilter = nil }
        if r.filmFormatMM == 36 { r.filmFormatMM = nil }
        if r.sceneCurve?.isIdentity == true { r.sceneCurve = nil }
        if r.leakKind?.isEmpty == true || r.leakKind == "off" { r.leakKind = nil }
        if r.leakAmount == 1 { r.leakAmount = nil }
        if (r.leakEdge ?? 0) <= 0 { r.leakEdge = nil }
        if r.leakSeed == 0 { r.leakSeed = nil }
        if r.watermarks?.isEmpty == true { r.watermarks = nil }
        if r.repairs?.isEmpty == true { r.repairs = nil }
        if r.localAdjustments?.isEmpty == true { r.localAdjustments = nil }
        if let g = r.sceneBalance, g.count != 3 || g.allSatisfy({ abs($0 - 1) < 1e-6 }) { r.sceneBalance = nil }
        if r.diffusionFamily?.isEmpty == true { r.diffusionFamily = nil }
        if r.diffusionStrength == 0.5 { r.diffusionStrength = nil }
        if r.lensCharacter?.isEmpty == true { r.lensCharacter = nil }
        if r.lensAmount == 1 { r.lensAmount = nil }
        if r.noFilm == true {
            r.hdr = nil                     // no film, no film highlights to lift
            r.filmBorderEnabled = false     // nor a film edge
            if r.dateBackPlacement == DateBackPlacement.rebate.rawValue { r.dateBackPlacement = DateBackPlacement.frame.rawValue }
        } else { r.noFilm = nil }
        return r
    }

    // Read-only views of the recipe, in the shapes the controls want.
    var params: [String: Double] { recipe.params }

    var filmStock: String { recipe.filmStock }

    var printStock: String { recipe.printStock }

    var adjustments: Adjustments { recipe.adjustments ?? Adjustments() }

    var paperGrade: String { recipe.paperGrade ?? PaperGrade.standard }

    var edgeText: String { recipe.edgeText ?? "" }

    var antihalationRemoved: Bool { recipe.antihalationRemoved ?? false }

    var exposureMethod: String { recipe.exposureMethod ?? "balanced" }

    var lensFilter: String { recipe.lensFilter ?? "" }

    var filmFormatMM: Double { recipe.filmFormatMM ?? 36 }

    var sceneCurve: CurveSet { recipe.sceneCurve ?? CurveSet() }

    var leakKind: String { recipe.leakKind ?? "" }

    var leakAmount: Double { recipe.leakAmount ?? 1 }

    var diffusionFamily: String { recipe.diffusionFamily ?? "" }

    var diffusionStrength: Double { recipe.diffusionStrength ?? 0.5 }

    var lensCharacter: String { recipe.lensCharacter ?? "" }

    var lensAmount: Double { recipe.lensAmount ?? 1 }

    var filmBorderEnabled: Bool { recipe.filmBorderEnabled }

    var overscanFormat: String { recipe.overscanFormat }

    var stripOrientation: FilmStripOrientation { FilmStripOrientation(rawValue: recipe.stripOrientation) ?? .automatic }

    var dateBackEnabled: Bool { recipe.dateBackEnabled }

    var dateBackStyle: DateBackStyle { DateBackStyle(rawValue: recipe.dateBackStyle) ?? .lcd }

    var dateBackPlacement: DateBackPlacement { DateBackPlacement(rawValue: recipe.dateBackPlacement) ?? .frame }

    var dateBackCorner: DateBackCorner { DateBackCorner(rawValue: recipe.dateBackCorner) ?? .br }

    /// A black-and-white film printed on a silver paper: the grade applies.
    var isSilverPrint: Bool { catalog.isMonochrome(filmStock) && catalog.isMonochrome(printStock) }

    func canPrint(on paper: String) -> Bool { catalog.canPrint(film: filmStock, on: paper) }

    // The controls' setters, each one `edit`. Kept so the pages read as before.
    func parameterChanged(_ key: String, _ value: Double) { edit { $0.params[key] = value } }

    func setAdjustments(_ a: Adjustments) { edit { $0.adjustments = a } }

    func setPaperGrade(_ g: String) { edit { $0.paperGrade = g } }

    func setEdgeText(_ t: String) { edit { $0.edgeText = String(t.trimmingCharacters(in: .whitespaces).prefix(24)) } }

    func setAntihalationRemoved(_ on: Bool) { edit { $0.antihalationRemoved = on } }

    func setHDREnabled(_ on: Bool) { edit { $0.hdr = on ? true : nil } }

    func setExposureMethod(_ m: String) { edit { $0.exposureMethod = m } }

    func setLensFilter(_ f: String) { edit { $0.lensFilter = f } }

    func setFilmFormat(_ mm: Double) { edit { $0.filmFormatMM = mm } }

    func setSceneCurve(_ c: CurveSet) { edit { $0.sceneCurve = c } }

    func setLeak(kind: String? = nil, amount: Double? = nil, edge: Double? = nil) {
        edit { r in
            if let kind { r.leakKind = kind }
            if let amount { r.leakAmount = amount }
            if let edge { r.leakEdge = edge }
        }
    }

    /// 随机: a new place and shape for this photo's leak (never the one it has); `false` goes back to the body's.
    func shuffleLeak(_ on: Bool = true) {
        edit { r in
            guard on else { r.leakSeed = nil; return }
            var next = r.leakSeed ?? 0
            while next == (r.leakSeed ?? 0) { next = Int.random(in: 1...Int(Int32.max)) }
            r.leakSeed = next
        }
    }

    func setDiffusion(family: String? = nil, strength: Double? = nil) {
        edit { r in
            if let family { r.diffusionFamily = family }
            if let strength { r.diffusionStrength = strength }
        }
    }

    func setLens(character: String? = nil, amount: Double? = nil) {
        edit { r in
            if let character { r.lensCharacter = character }
            if let amount { r.lensAmount = amount }
        }
    }

    struct EditSnapshot: Equatable {
        var recipe: PhotoRecipe
        var crop: FrameCrop
    }

    /// Switch the editor's controls to a stored look. Missing parameter keys
    /// are filled from the catalogue by `normalizedParams`.
    func apply(_ stored: PhotoRecipe) {
        layer2Source = nil
        recipe = normalized(stored)
    }

    func openLibraryPhoto(_ id: UUID) async {
        guard libraryBusy == nil,
              let photo = library.first(where: { $0.id == id }) else {
            NSLog("SpektraLab open: refused (busy: %@)", libraryBusy ?? "no")
            if let busy = libraryBusy { libraryMessage = String(localized: "稍等，\(busy)") }
            return
        }
        guard engine != nil else {
            libraryMessage = String(localized: "引擎还在准备，请稍后再试")
            return
        }
        libraryBusy = String(localized: "正在打开 \(photo.name)…")
        let openStarted = CACurrentMediaTime()
        func lap(_ what: String) { NSLog("SpektraLab timing open: %@ at %.0f ms", what, (CACurrentMediaTime() - openStarted) * 1000) }
        // No stand-in picture while opening (the owner, 2026-12-03: the kept develop flashing before the canvas felt
        // disjointed); an open takes ~0.3 s, the viewer's 编辑 spinner or the wall's 正在打开 covers it.
        defer { openingPreview = nil }
        // The last photo's picture must not show for this one.
        renderTask?.cancel()
        show(nil)
        // Develops already running on the engine's one session finish first (new ones refuse while `libraryBusy`).
        while editor.thumbnailRenders > 0 { try? await Task.sleep(nanoseconds: 15_000_000) }
        lap("engine free")
        await ensureCameraEV(id)
        apply(photo.recipe)
        crop = photo.crop ?? FrameCrop()
        dateStampDate = photo.createdAt
        shootingDataText = "1/125  F2.8  ISO 400  50mm"
        do {
            lap("camera EV")
            let data = try await originalData(for: photo)
            lap("read \(data.count / 1_048_576) MB")
            let hint = photo.typeIdentifier.flatMap(UTType.init)
            try await loadPhoto(data: data, typeHint: hint, name: photo.name, cacheID: id)
            lap("loaded and rendered")
            // As normalised against this photo, so opening and closing it untouched is no edit.
            editingBaseRecipe = recipe
            editingBaseCrop = crop
            editingPhotoID = id
            resetHistory()
            libraryBusy = nil
            libraryMessage = nil
        } catch {
            libraryBusy = nil
            libraryMessage = String(localized: "无法打开 \(photo.name)：\(error.localizedDescription)")
            state = .failed(error.localizedDescription)
        }
    }

    /// Leave the editor and put the current look back on the wall. The recipe
    /// is saved synchronously; the thumbnail is refreshed right after, so
    /// returning never waits for a second render.
    func closeEditor() {
        guard let id = editingPhotoID else { return }
        // An edit made in the last 0.6 s before closing becomes its history step now (it was dropped otherwise).
        settleTask?.cancel()
        settle()
        let recipe = currentRecipe
        let changed = recipe != editingBaseRecipe || crop != editingBaseCrop
        if let data = try? JSONEncoder().encode(recipe) { UserDefaults.standard.set(data, forKey: Self.lastRecipeKey) }
        if let index = library.firstIndex(where: { $0.id == id }) {
            library[index].recipe = recipe
            library[index].isEdited = library[index].isEdited || changed
        }
        saveLibraryManifest()
        renderTask?.cancel()
        editingPhotoID = nil
        settled = nil
        undoStack = []
        redoStack = []
        editingBaseRecipe = nil
        libraryMessage = nil
        // Only a changed photo is developed again (the owner: closing an untouched photo redid its thumbnail, and that
        // also made its large develop stale). Its thumbnail and large develop together, in the background, through the
        // develop queue — nothing blocks the wall. A batch export refreshes its own after the batch (`exportPhotos`).
        if changed && !batchExporting { queueDevelop(id) }
    }

    /// Copy one photo's look for the paste action. The recipe is also written
    /// to the app's own clipboard (and the system pasteboard as JSON), so it
    /// survives a relaunch without reading the user's pasteboard unasked.
    func copyRecipe(from id: UUID) {
        guard var photo = library.first(where: { $0.id == id }) else { return }
        photo.recipe.repairs = nil         // the photo's own specks, not part of the look
        clipboardRecipe = photo.recipe
        recipeSourcePhotoID = id
        saveClipboardRecipe(photo.recipe)
        libraryMessage = String(localized: "已复制 \(filmName(for: photo.recipe.filmID)) 配方")
        if let data = try? JSONEncoder().encode(photo.recipe) {
            UIPasteboard.general.string = "spektralab-recipe:v1:" + data.base64EncodedString()
        }
    }

}
