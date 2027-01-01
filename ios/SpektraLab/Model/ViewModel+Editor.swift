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
        setShowingOriginal(false)          // what is changed is to be seen
        let before = recipe
        recipe = next
        respond(from: before, to: next)
    }

    /// The cheapest work that brings the canvas to the new look.
    func respond(from a: PhotoRecipe, to b: PhotoRecipe) {
        if b.exposureMethod == PhotoRecipe.newPhotoMeter, b.exposureMethod != a.exposureMethod,
           let id = editingPhotoID, editingPhoto?.cameraEV == nil {
            Task {          // developed by the safe meter until what the camera metered is known
                await ensureCameraEV(id, for: b)
                guard editingPhotoID == id, editingPhoto?.cameraEV != nil else { return }
                paramsDirty = true
                scheduleRender()
            }
        }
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

    /// One spelling for every look: defaults stored as nil (so undo and "edited" compare equal looks as equal), and the
    /// stock rules held. What this photo's gate cannot do (a date on a panorama) stays in the look and off the wire:
    /// dropped here, it was gone for the next crop, undo or photo too.
    func normalized(_ input: PhotoRecipe) -> PhotoRecipe {
        var r = input
        r.params = r.normalizedParams
        // By the catalogue, not the pickers' lists: with 实验性功能 off a photo keeps the held-back film it was developed on.
        if !catalog.films.isEmpty {
            if catalog.stock(r.filmStock)?.support != .film { r.filmStock = StockCatalog.defaultFilm }
            if catalog.stock(r.printStock)?.support != .paper { r.printStock = StockCatalog.defaultPaper }
        }
        // A black-and-white film prints on its silver paper, a colour one on colour paper.
        if !catalog.canPrint(film: r.filmStock, on: r.printStock), let own = catalog.ownPaper(of: r.filmStock) {
            r.printStock = own
        }
        if r.overscanFormat != FilmGateCatalog.automaticID, FilmGateCatalog.gate(id: r.overscanFormat) == nil {
            r.overscanFormat = FilmGateCatalog.automaticID
        }
        // Not `isNeutral`: a LUT switched off, at 0 % or gone from the shelf and 暗角's midpoint before its amount draw
        // nothing and stay the photo's. Dropped here, their own controls sprang back under the finger.
        if r.adjustments == Adjustments() { r.adjustments = nil }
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

    /// As the canvas has it; the look itself keeps 片边 on while it is set aside.
    var filmBorderEnabled: Bool { recipe.filmBorderEnabled && !editor.edgeAside }

    /// Takes the film edge off the canvas for a tool that works on the bare picture, and puts it back when that closes. Not an
    /// edit: nothing in the history, and closing the photo or losing the app in between leaves 片边 on.
    func setEdgeAside(_ aside: Bool) {
        guard editor.edgeAside != aside, recipe.filmBorderEnabled || !aside, !exporting else { return }
        (editor.edgeAside, editor.edgeLeaving) = (aside, aside)
        editor.printScale = nil             // the canvas's picture is the other one's until the next is drawn
        if editingPhotoID != nil { reloadPreviewForFilmEffect() }
    }

    /// 片边 is on, or still in the picture on the canvas: no place on it is the photograph's yet.
    var edgeInTheWay: Bool { filmBorderEnabled || editor.edgeLeaving }

    var overscanFormat: String { recipe.overscanFormat }

    /// A square frame has no direction.
    var stripOrientation: FilmStripOrientation {
        selectedGate.isSquare ? .automatic : FilmStripOrientation(rawValue: recipe.stripOrientation) ?? .automatic
    }

    var dateBackEnabled: Bool { recipe.dateBackEnabled }

    var dateBackStyle: DateBackStyle { DateBackStyle(rawValue: recipe.dateBackStyle) ?? .lcd }

    var dateBackOrder: DateBackOrder { DateBackOrder(rawValue: recipe.dateOrder ?? "") ?? .japan }

    var dateBackPlacement: DateBackPlacement { DateBackPlacement(rawValue: recipe.dateBackPlacement) ?? .frame }

    var dateBackCorner: DateBackCorner { DateBackCorner(rawValue: recipe.dateBackCorner) ?? .br }

    /// The film itself is what is seen: a slide, or a negative with 扫描底片 on. No paper, no enlarger.
    var isScanned: Bool { catalog.isSlide(filmStock) || recipe.isOn(.scanFilm) }

    /// A black-and-white film printed on a silver paper: the grade applies.
    var isSilverPrint: Bool { isPrinted(recipe) && catalog.isMonochrome(filmStock) && catalog.isMonochrome(printStock) }

    func canPrint(on paper: String) -> Bool { catalog.canPrint(film: filmStock, on: paper) }

    // The controls' setters, each one `edit`. Kept so the pages read as before.
    func parameterChanged(_ key: String, _ value: Double) {
        edit {
            $0.params[key] = value
            // One of the two at a time, as the Mac app: with both on the scan won and the other switch did nothing.
            if value >= 0.5, key == FilmParam.scanFilm.key { $0.params[FilmParam.digitalIntermediate.key] = 0 }
            if value >= 0.5, key == FilmParam.digitalIntermediate.key { $0.params[FilmParam.scanFilm.key] = 0 }
        }
    }

    func setAdjustments(_ a: Adjustments) { edit { $0.adjustments = a } }

    /// LUT `id` got another encoding, was deleted or came back; the looks with it are the same: draw the open photo again
    /// and develop the wall's.
    func lutChanged(_ id: String) {
        if adjustments.lut?.id == id { runLayer2(); refreshHDR() }
        for photo in library where photo.recipe.adjustments?.lut.map({ $0.id == id && $0.acts }) == true { queueDevelop(photo.id) }
    }

    func setPaperGrade(_ g: String) { edit { $0.paperGrade = g } }

    func setEdgeText(_ t: String) { edit { $0.edgeText = t } }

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

    /// `fades`: the editor fades in over the wall. Under 查看 it is there at once, and that page goes off it.
    func openLibraryPhoto(_ id: UUID, fades: Bool = true) async {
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
        editor.openingPhotoID = id
        defer { editor.openingPhotoID = nil }
        let openStarted = CACurrentMediaTime()
        func lap(_ what: String) { NSLog("SpektraLab timing open: %@ at %.0f ms", what, (CACurrentMediaTime() - openStarted) * 1000) }
        // No stand-in picture while opening (the owner, 2026-12-03: the kept develop flashing before the canvas felt
        // disjointed); an open takes ~0.3 s, the viewer's 编辑 spinner or the wall's 正在打开 covers it.
        // The last photo's picture must not show for this one.
        cancelRender()
        show(nil)
        // Develops already running on the engine's one session finish first (new ones refuse while `libraryBusy`).
        while editor.thumbnailRenders > 0 { try? await Task.sleep(nanoseconds: 15_000_000) }
        lap("engine free")
        await ensureCameraEV(id)
        (editor.edgeAside, editor.edgeLeaving) = (false, false)
        apply(photo.recipe)
        crop = photo.crop ?? FrameCrop()
        do {
            lap("camera EV")
            let data = try await originalData(for: photo)
            lap("read \(data.count / 1_048_576) MB")
            editor.stamp = await stamp(of: photo, data: data)
            let hint = photo.typeIdentifier.flatMap(UTType.init)
            try await loadPhoto(data: data, typeHint: hint, name: photo.name, cacheID: id)
            lap("loaded and rendered")
            // As normalised against this photo, so opening and closing it untouched is no edit.
            editingBaseRecipe = recipe
            editingBaseCrop = crop
            withTransaction(\.disablesAnimations, !fades) { editingPhotoID = id }
            resetHistory()
            libraryBusy = nil
            libraryMessage = nil
        } catch {
            libraryBusy = nil
            let why = words(error)
            libraryMessage = String(localized: "无法打开 \(photo.name)：\(why)")
            state = .failed(why)
        }
    }

    /// Leave the editor and put the current look back on the wall. The recipe
    /// is saved synchronously; the thumbnail is refreshed right after, so
    /// returning never waits for a second render. True when the look has changed, and is being developed.
    @discardableResult func closeEditor() -> Bool {
        guard let id = editingPhotoID else { return false }
        (editor.edgeAside, editor.edgeLeaving) = (false, false)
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
        cancelRender()
        editingPhotoID = nil
        dropDetail()
        estimateTask?.cancel()
        estimateTiles = nil
        settled = nil
        undoStack = []
        redoStack = []
        editingBaseRecipe = nil
        libraryMessage = nil
        // Only a changed photo is developed again (the owner: closing an untouched photo redid its thumbnail, and that
        // also made its large develop stale). Its thumbnail and large develop together, in the background, through the
        // develop queue — nothing blocks the wall.
        if changed { queueDevelop(id) }
        return changed
    }

    /// Copy one photo's look for the paste action. The recipe is also written
    /// to the app's own clipboard (and the system pasteboard as JSON), so it
    /// survives a relaunch without reading the user's pasteboard unasked.
    func copyRecipe(from id: UUID) {
        // The open photo's as it is now: the library has it as it was before these edits until the editor closes.
        guard let look = (id == editingPhotoID ? currentRecipe : library.first { $0.id == id }?.recipe)?.look else { return }
        clipboardRecipe = look
        recipeSourcePhotoID = id
        saveClipboardRecipe(look)
        libraryMessage = String(localized: "已复制 \(filmName(for: look.filmID)) 配方")
        if let data = try? JSONEncoder().encode(look) {
            UIPasteboard.general.string = "spektralab-recipe:v1:" + data.base64EncodedString()
        }
    }

}
