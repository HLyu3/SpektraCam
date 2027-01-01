//  ViewModel+Parameters.swift — the develop parameters and their wire; the film grid (胶片 › 对比). Split out of ViewModel+Editor.swift (2026-12-03).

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
    // MARK: - parameters


    /// Dismiss an error notice without losing the picture already on screen.
    func dismissFailure() {
        if case .failed = state {
            state = renderedTexture == nil ? .empty : .ready
        }
    }

    /// A parameter changed. Mark the render stale and schedule one.
    /// Turn the physical film edge on or off. The picture is re-opened at the gate's shape
    /// (`respond` reloads it): the engine refuses a crop that is not the format's.
    func setFilmBorderEnabled(_ enabled: Bool) { edit { $0.filmBorderEnabled = enabled } }

    /// Pick an explicit gate, or automatic matching against the photograph.
    func setOverscanFormat(_ id: String) {
        guard id == FilmGateCatalog.automaticID || FilmGateCatalog.gate(id: id) != nil else { return }
        // A gate is only seen with the film edge: picking one turns the edge on (with it off, a tap on a cine gauge
        // changed nothing on screen — the owner read it as broken).
        edit {
            $0.overscanFormat = id
            if id != FilmGateCatalog.automaticID { $0.filmBorderEnabled = true }
        }
    }

    /// Which way the strip runs; re-crops the frame, never rotates the picture.
    func setStripOrientation(_ orientation: FilmStripOrientation) {
        guard !selectedGate.isSquare || orientation == .automatic else { return }
        edit { $0.stripOrientation = orientation.rawValue }
    }

    func setDateBackEnabled(_ enabled: Bool) {
        guard !enabled || dateBackAvailable else { return }
        edit { $0.dateBackEnabled = enabled }
    }

    func setDateBackStyle(_ style: DateBackStyle) { edit { $0.dateBackStyle = style.rawValue } }

    func setDateBackPlacement(_ placement: DateBackPlacement) { edit { $0.dateBackPlacement = placement.rawValue } }

    func setDateBackCorner(_ corner: DateBackCorner) { edit { $0.dateBackCorner = corner.rawValue } }

    /// The photograph's own day or data line again = nothing written by hand.
    func setDateStampDate(_ date: Date) {
        edit { $0.dateStamp = Calendar.current.isDate(date, inSameDayAs: editor.stamp.day) ? nil : date }
    }

    func setShootingDataText(_ line: String) { edit { $0.shootingData = line == editor.stamp.data ? nil : line } }

    /// A gate change has to reload the preview because the crop is applied
    /// before the engine sees the frame. A toggle-off reloads the full frame,
    /// restoring the part the rebate had cropped away.
    func reloadPreviewForFilmEffect() {
        guard !exporting else { return }
        guard originalData != nil else {
            if frame != nil { paramsDirty = true; scheduleRender() }
            return
        }
        effectReloadNeeded = true
        guard !effectReloadRunning else { return }
        effectReloadRunning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            while self.effectReloadNeeded {
                self.effectReloadNeeded = false
                self.state = .importing
                self.statusText = self.filmBorderEnabled
                    ? String(localized: "正在裁切到 \(self.gateDisplayName)…")
                    : String(localized: "正在重新曝光…")
                do {
                    guard let data = self.originalData else { break }
                    let sourceGeneration = self.sourceGeneration
                    let hint = self.originalTypeHint
                    let crop = self.crop
                    let gains = self.recipe.sceneBalance, repairs = self.recipe.repairs
                    let cache = self.editingPhotoID.map(self.previewFrameURL)       // a crop or turn: no new decode
                    let decoded = try await Task.detached(priority: .userInitiated) {
                        try Self.previewFrame(data: data, typeHint: hint, cache: cache).healed(repairs).applying(crop).balanced(gains)
                    }.value
                    guard sourceGeneration == self.sourceGeneration else { continue }
                    let framed = await self.framed(decoded)
                    guard sourceGeneration == self.sourceGeneration else { continue }
                    try await self.loadFrame(framed)
                } catch {
                    self.state = .failed(words(error))
                    self.statusText = String(localized: "片边载入失败")
                }
            }
            self.effectReloadRunning = false
            if self.effectReloadNeeded { self.reloadPreviewForFilmEffect() }
        }
    }

    /// The film changed: its own paper comes with it (a silver film its silver paper), or the
    /// paper whose preview table was baked for it. `respond` reopens.
    func filmChanged(_ stock: String) {
        edit { r in
            r.noFilm = nil
            r.filmStock = stock
            r.printStock = paper(for: stock)     // as a shot on this film prints (camera roll: the same rule)
        }
    }

    /// 相机测光's measure for a photo, once: how far its linear decode sits under the camera's own develop of it.
    /// The RAW decode changed (2026-11-17: upstream's +1 EV and no shadow bias): every 相机 measure taken against the
    /// old decode is forgotten once and taken again (`ensureCameraEV`), or those shots would print a stop over.
    func forgetCameraEVsOnce() {
        let key = "SpektraLab.cameraEV.decodeV2"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        var changed = false
        for i in library.indices where library[i].cameraEV != nil { library[i].cameraEV = nil; changed = true }
        if changed { saveLibraryManifest() }
    }

    /// `look`: the open photo's look as it is; else the one it is kept with.
    func ensureCameraEV(_ id: UUID, for look: PhotoRecipe? = nil) async {
        // Only for a photo on 相机测光: it decodes the file twice (0.9 s of every open, measured, for nothing).
        guard let photo = library.first(where: { $0.id == id }), photo.cameraEV == nil,
              (look ?? photo.recipe).exposureMethod == PhotoRecipe.newPhotoMeter,
              let data = try? await originalData(for: photo) else { return }
        let hint = photo.typeIdentifier.flatMap(UTType.init)
        let ev = await Task.detached(priority: .userInitiated) { ImageDecoder.cameraExposureEV(data: data, typeHint: hint) }.value
        guard let ev, let i = library.firstIndex(where: { $0.id == id }) else { return }
        library[i].cameraEV = ev
        saveLibraryManifest()
        NSLog("SpektraLab camera meter: %@ %+.2f EV", photo.name, ev)
    }

    /// The paper a film prints on when it is chosen — the editor and a camera roll use this one rule, so a shot and
    /// the same film picked later match. A silver film: its own paper; else the recommended paper last picked for it
    /// in the camera's 冲印 menu, or its first (`StockCatalog.recommendedPapers`); else Crystal Archive. A paper
    /// outside the recommendations, picked in the camera, lasts one visit (`CameraView.paperPick`).
    func paper(for film: String) -> String {
        if catalog.isMonochrome(film), let own = catalog.ownPaper(of: film) { return own }
        let recommended = StockCatalog.recommendedPapers(for: film).filter { catalog.canPrint(film: film, on: $0) }
        // One of its recommended papers picked in the camera's 冲印 menu stays this film's paper.
        if let picked = UserDefaults.standard.string(forKey: StockCatalog.filmPaperKey(film)), recommended.contains(picked) {
            return picked
        }
        if let first = recommended.first { return first }
        return catalog.canPrint(film: film, on: StockCatalog.defaultPaper) ? StockCatalog.defaultPaper
            : (catalog.ownPaper(of: film) ?? StockCatalog.defaultPaper)
    }

    func chooseNoFilm() { edit { $0.noFilm = true } }

    /// 无胶片: the original as the system renders it (RAW with its default look), scaled to `maxLongEdge`,
    /// cut by the photo's crop, in `space`, 16-bit. `tiles`: parts of that alone (`ExportWriter.mosaic`).
    nonisolated static func plainPicture(_ data: Data, maxLongEdge: Int, crop: FrameCrop?, space: CGColorSpace,
                                         typeHint: UTType? = nil, tiles: Bool = false) throws -> CGImage {
        var image = ImageDecoder.systemPicture(data, type: typeHint)
        // A RAW Core Image cannot develop comes back nil or as its embedded preview.
        let declared = ExportWriter.pixelSize(of: data).map { max($0.width, $0.height) } ?? 0
        let isRAW = typeHint?.conforms(to: .rawImage) == true
        // A RAW under 1024 px is its embedded preview (Mamiya MEF's 192×144 TIFF).
        if image.map({ let long = Int(max($0.extent.width, $0.extent.height))
            return long * 2 < declared || (isRAW && (long < 1024 || ImageDecoder.isBlack($0))) }) ?? true {
            image = try linearImage(ImageDecoder.decode(data: data, maxLongEdge: maxLongEdge, typeHint: typeHint))
        } else {
            image = image.map { SonyLens.corrected($0, data: data) }        // the decoder's own comes corrected
        }
        guard var image else { throw DecodeError.unreadable(String(localized: "无法读取原图")) }
        image = image.noLonger(than: maxLongEdge)
        if let crop, !crop.isIdentity { image = crop.applied(to: image) }
        let context = CIContext(options: [.cacheIntermediates: false])
        if tiles {
            // Core Image draws a large picture through half floats, a small or a straightened one straight into the 16
            // bits, and a TIFF of those is up to 44 % larger: the tiles go the picture's own way.
            image = ExportWriter.mosaic(image)
            if crop == nil || crop!.angle == 0 && !crop!.hasKeystone,
               let halves = context.createCGImage(image, from: image.extent, format: .RGBAh, colorSpace: space) { image = CIImage(cgImage: halves) }
        }
        // Drawn now: put off until the rows are asked for, a straightened crop's HEIF came out black (its writer got none).
        guard let picture = GPUWork.run({
            context.createCGImage(image, from: image.extent, format: .RGBA16, colorSpace: space, deferred: false)
        }) else {
            throw DecodeError.unreadable(String(localized: "无法渲染原图"))
        }
        return picture.opaque
    }

    /// A decoded frame (linear ProPhoto floats, LibRaw's for the formats Core Image cannot read) as a CIImage.
    nonisolated static func linearImage(_ frame: DecodedFrame) throws -> CIImage {
        guard let linear = ImageDecoder.linearProPhoto else { throw DecodeError.unreadable("ProPhoto RGB is unavailable") }
        let n = frame.width * frame.height
        var rgba = [Float16](repeating: 1, count: n * 4)
        frame.pixels.withUnsafeBufferPointer { p in
            // LibRaw's frame is the bare sensor exposure, with none of the lift a camera's own rendering adds (a
            // Kodak DCR looked dark next to the same photo on film, which the engine meters). Meter it like the
            // film path: log-average luminance to 18 % grey, within ±2 EV.
            var sum = 0.0, count = 0
            for i in stride(from: 0, to: n, by: 7) {
                let y = 0.288 * Double(p[i * 3]) + 0.712 * Double(p[i * 3 + 1])   // ProPhoto luminance
                sum += log(max(y, 1e-4)); count += 1
            }
            let gain = Float(min(max(0.18 / exp(sum / Double(max(count, 1))), 0.25), 4))
            for i in 0..<n {
                rgba[i * 4] = Float16(p[i * 3] * gain); rgba[i * 4 + 1] = Float16(p[i * 3 + 1] * gain)
                rgba[i * 4 + 2] = Float16(p[i * 3 + 2] * gain)
            }
        }
        return CIImage(bitmapData: rgba.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: frame.width * 8,
                       size: CGSize(width: frame.width, height: frame.height), format: .RGBAh, colorSpace: linear)
    }

    func paperChanged(_ stock: String) {
        guard catalog.canPrint(film: filmStock, on: stock) else {
            statusText = catalog.isMonochrome(filmStock) ? String(localized: "黑白胶片只能印在黑白相纸上") : String(localized: "黑白相纸只能印黑白胶片")
            return
        }
        edit {
            $0.printStock = stock
            // A paper chosen prints on it (the Mac app's rule): under a scan or an intermediate nothing moved, whatever was picked.
            $0.params[FilmParam.scanFilm.key] = 0
            $0.params[FilmParam.digitalIntermediate.key] = 0
        }
    }

    // MARK: - film grid (胶片 › 对比)


    /// Develops the open photo's frame (≈ 480 px) through every film, one open after another on the engine's
    /// session, then gives the session back to the editor. Upstream's film cards (2.4.1 `StockPreviews`), as a sheet:
    /// the frame's own look, without the film edge, the date and 后期.
    func startFilmGrid() {
        guard filmGridTask == nil, !exporting, recipe.noFilm != true, let frame, let engine else { return }
        // Which film and paper the photo has now does not change any card (each has its own): not in the key.
        var keyed = currentRecipe; keyed.filmStock = ""; keyed.printStock = ""
        let key = "\(editingPhotoID?.uuidString ?? "")|\(exportLookKey(recipe: keyed, crop: crop.isIdentity ? nil : crop))"
        if key != filmGridKey { filmGrid = [:]; filmGridKey = key }
        // The film on the photo first, then the shelf in order; cards already made are kept.
        let shelf = films.map(\.id)
        let ids = (shelf.filter { $0 == filmStock } + shelf.filter { $0 != filmStock }).filter { filmGrid[$0] == nil }
        guard !ids.isEmpty else { return }
        filmGridRunning = true
        engineLent = true
        // Small and colour-only: a card is for comparing colour and tone, so grain, halation, glare, the lens's
        // blur, leaks and diffusion are off (they cost most of a develop and do not show at this size).
        let small = frame.downsampled(longEdge: 640)
        filmGridTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for id in ids {
                if Task.isCancelled { break }
                var r = self.currentRecipe
                r.noFilm = nil
                r.filmStock = id
                r.printStock = self.paper(for: id)
                r = self.normalized(r)
                r.filmBorderEnabled = false
                r.dateBackEnabled = false
                var delta = r.engineDelta(filmName: self.filmName(for: id), frameNumber: 12,
                                          imageAspect: CGFloat(small.width) / CGFloat(max(small.height, 1)),
                                          stamp: self.editor.stamp,
                                          cameraEV: self.editingPhoto?.cameraEV)
                delta[ParamDefaults.productDefaultsKey] = .bool(true)
                delta["preview_long_edge"] = .number(800)        // the engine's least (800…8192; 480 was refused)
                for (k, v) in [("grain_active", ParamValue.bool(false)), ("halation_active", .bool(false)),
                               ("glare_active", .bool(false)), ("lens_blur_um", .number(0)), ("leak_kind", .string("off")),
                               ("leak_edge", .number(0)), ("diffusion_filter_active", .bool(false)),
                               ("lens_aberrations_active", .bool(false))] { delta[k] = v }
                let open = delta
                let started = Date()
                do {
                    let image = try await engine.perform { () -> CGImage in
                        try small.pixels.withUnsafeBufferPointer { buffer in
                            guard let base = buffer.baseAddress else { throw EngineError.failed(status: -1, message: String(localized: "空")) }
                            _ = try engine.open(pixels: EnginePixels(data: base, width: small.width, height: small.height),
                                                params: open)
                        }
                        try engine.solve(target: "both")
                        return try engine.renderBitmap(tier: "live", reprint: false).cgImage
                    }
                    self.filmGrid[id] = UIImage(cgImage: image)
                    #if DEBUG
                    var px = [UInt8](repeating: 0, count: 4)
                    if let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
                        c.interpolationQuality = .medium
                        c.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    }
                    NSLog("SpektraLab film grid: %@ %.0f ms mean %d %d %d", id, Date().timeIntervalSince(started) * 1000,
                          Int(px[0]), Int(px[1]), Int(px[2]))
                    #else
                    NSLog("SpektraLab film grid: %@ %.0f ms", id, Date().timeIntervalSince(started) * 1000)
                    #endif
                } catch {
                    NSLog("SpektraLab film grid: %@ FAILED %@", id, error.localizedDescription)
                }
            }
            // The editor's session back, as it was.
            self.engineLent = false
            self.filmGridRunning = false
            self.filmGridTask = nil
            self.reopenAndRender()
        }
    }

    /// The sheet closed: stop after the card being made (the session is handed back then).
    func stopFilmGrid() { filmGridTask?.cancel() }

    /// Reopen the session with the current stocks and parameters.
    func reopenAndRender() {
        // The export's bitmap still borrows the engine's buffers; reopening now
        // frees them under it (a crash). Export reopens itself when it is done.
        guard !exporting, !engineLent else { return }
        guard let frame, let engine else { return }
        let openDelta = currentOpenDelta()
        let place = currentRecipe.placesAutomatically
        paramsDirty = false         // all in the open; a change made while it runs is not
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await engine.perform {
                    // The pointer has to outlive the call: the engine borrows
                    // the pixels for the duration of `open` and copies what
                    // it keeps.
                    try frame.pixels.withUnsafeBufferPointer { buffer in
                        guard let base = buffer.baseAddress else {
                            throw EngineError.failed(status: -1, message: String(localized: "解码结果为空"))
                        }
                        _ = try engine.open(pixels: EnginePixels(
                            data: base,
                            width: frame.width,
                            height: frame.height), params: openDelta)
                    }
                    try engine.solve(placement: place)
                }
                NSLog("SpektraLab reopen: session ready")
                self.scheduleRender()
            } catch {
                NSLog("SpektraLab reopen: FAILED %@", error.localizedDescription)
                self.state = .failed(words(error))
            }
        }
    }
}
