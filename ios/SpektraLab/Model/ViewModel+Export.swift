//  ViewModel+Export.swift — exporting, and the export sheet's size estimate.
//  Stored state stays in `ViewModel.swift` (extensions cannot hold it).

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

extension ExportMemory {
    /// With what the phone has free now. (The simulator reports no limit: 0.)
    static func now(original: Int, print: Int, filmEdge: Bool, keepInMemory: Bool = false, noFilm: Bool = false) -> ExportMemory {
        let physical = Double(ProcessInfo.processInfo.physicalMemory), free = os_proc_available_memory()
        let disk = try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        return ExportMemory(original: Double(original), print: Double(print), filmEdge: filmEdge,
                            available: free > 0 ? Double(free) : physical, physical: physical, disk: Double(disk ?? 0),
                            keepInMemory: keepInMemory, noFilm: noFilm)
    }
}

extension ViewModel {
    // MARK: - exporting

    /// What this phone can make of the open photo's export now.
    func exportMemory(original: (width: Int, height: Int)) -> ExportMemory {
        let print = exportPrintSize(source: original)
        return .now(original: original.width * original.height, print: print.width * print.height, filmEdge: filmBorderEnabled,
                    noFilm: recipe.noFilm == true)
    }

    /// What the editor says when an export ends (a capsule for a few seconds).
    struct ExportNotice: Equatable { let ok: Bool; let text: String; let id = UUID() }

    /// The look a print is developed with, as a key: the recipe and the crop. Equal keys = the same print.
    func exportLookKey(recipe: PhotoRecipe, crop: FrameCrop?) -> String {
        struct Look: Encodable { let recipe: PhotoRecipe; let crop: FrameCrop? }
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(Look(recipe: recipe, crop: crop)).base64EncodedString()) ?? ""
    }

    /// The batch export's question: of these photos, which already have a print in Photos (`previousPrint`'s test),
    /// and how many of those were changed since.
    func previousPrints(of ids: [UUID]) -> (count: Int, changed: Int) {
        guard !ids.isEmpty else { return (0, 0) }       // a page asks at every redraw, its question open or not
        let wanted = Set(ids)
        let alive = stillPrinted(library.filter { wanted.contains($0.id) })
        let changed = alive.filter { $0.exportedLook != exportLookKey(recipe: $0.recipe, crop: $0.crop) }.count
        return (alive.count, changed)
    }

    /// Those whose print is still in Photos. Without full access the app cannot look: the print is taken to be there.
    func stillPrinted(_ photos: [LibraryPhoto]) -> [LibraryPhoto] {
        let prints = photos.compactMap(\.exportedAssetID)
        let there = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized ? PhotoAssets.existing(prints) : Set(prints)
        return photos.filter { $0.exportedAssetID.map(there.contains) ?? false }
    }

    /// The editor's photo already has a print in Photos: whether its look changed since. Nil when there is none
    /// (never exported, or deleted from Photos — read access permitting; without it the print is assumed there).
    func previousPrint() -> (assetID: String, changed: Bool)? {
        guard let photo = editingPhoto, let asset = photo.exportedAssetID else { return nil }
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
           PHAsset.fetchAssets(withLocalIdentifiers: [asset], options: nil).count == 0 { return nil }
        let now = exportLookKey(recipe: currentRecipe, crop: crop.isIdentity ? nil : crop)
        return (asset, photo.exportedLook != now)
    }

    /// Export the print at the source's full resolution.
    ///
    /// The export opens its own full-size session in the chosen output space, so afterwards the preview session is
    /// reopened: left behind, it would make every later preview look wrong.
    /// `replacing`: a print of this photo already in Photos, moved to Recently Deleted once the new one is saved.
    func export(toPhotos: Bool = false, replacing: String? = nil) async {
        guard !exporting else { return }
        guard let engine, let originalData, let scene = filmScene() else {
            statusText = String(localized: "还没有可导出的照片")
            return
        }
        setShowingOriginal(false)
        exporting = true
        estimateTask?.cancel()
        await estimateTask?.value                   // a decode under way holds memory
        if let plate = editor.plate {               // its memory, and its decode's where it is still being made
            dropDetail()
            _ = await plate.made.result
        }
        var options = exportOptions
        if toPhotos { options.destination = .photos }   // a batch never stops for a share sheet
        var failure: String?
        var doneText: String?
        state = .importing
        let started = Date()
        func stage(_ text: String) {
            statusText = String(localized: "导出：\(text)")
            NSLog("SpektraLab export: %@ (%.1fs, %d MB free)", text, Date().timeIntervalSince(started),
                  Int(os_proc_available_memory() >> 20))
        }
        stage(String(localized: "解码原图 · \(options.format.title) · \(options.colorSpace.title)"))
        // The lowest free memory of the whole export (sampled every 20 ms): what the memory cap is measured from.
        let watch = MemoryLowWater()
        let startFree = Int(os_proc_available_memory() >> 20)
        var planesInFiles = false
        defer {
            let low = watch.stop()
            NSLog("SpektraLab export: memory start %d MB, lowest %d MB, used %d MB, planes in %@", startFree, low, startFree - low,
                  planesInFiles ? "files" : "memory")
        }
        var shareURL: URL?
        var reopened = false

        do {
            let data = originalData
            let hint = originalTypeHint
            let frameCrop = crop
            let original = ExportWriter.pixelSize(of: data)
            let memory = original.map { exportMemory(original: $0) }
            let long = original.map { max($0.width, $0.height) } ?? 0
            let memoryCap = memory?.longEdge(of: long)
            planesInFiles = memory?.files ?? false
            if let memoryCap { NSLog("SpektraLab export: memory caps the long edge at %d px", memoryCap) }
            // The chosen size (导出尺寸) and the memory's, whichever is smaller; "shrunk" is said only for the memory's.
            let sizeCap = original.flatMap { exportSizeCap(original: $0, options: options) }
            var shrunkForMemory = memoryCap != nil && memoryCap! < (sizeCap ?? Int.max)
            var cap = [memoryCap, sizeCap].compactMap { $0 }.min()
            let noFilm = recipe.noFilm == true
            if let id = editingPhotoID { await ensureCameraEV(id, for: recipe) }
            var exportDelta = currentOpenDelta()
            exportDelta["output_color_space"] = .string(options.colorSpace.engineName)
            exportDelta["output_cctf_encoding"] = .bool(true)
            let openDelta = exportDelta
            let space = options.colorSpace
            let place = recipe.placesAutomatically

            /// The original decoded at `edge`, developed and printed whole on a session of its own.
            func develop(_ edge: Int?) async throws -> RenderedBitmap {
                var decoded: DecodedFrame? = try await Task.detached(priority: .userInitiated) { try scene.frame(edge) }.value
                stage(String(localized: "全尺寸渲染 \(decoded!.width)×\(decoded!.height)"))
                // The engine copies the pixels it keeps during `open`, so the float frame (~600 MB at
                // 48 MP) is let go right after it, before the full-size render needs the room.
                try await engine.perform { [full = decoded!] in
                    try full.pixels.withUnsafeBufferPointer { buffer in
                        guard let base = buffer.baseAddress else {
                            throw EngineError.failed(status: -1, message: String(localized: "解码结果为空"))
                        }
                        _ = try engine.open(pixels: EnginePixels(data: base, width: full.width, height: full.height), params: openDelta)
                    }
                }
                decoded = nil
                stage(String(localized: "引擎已载入原图"))
                return try await engine.perform { [planesInFiles] in
                    engine.planesInFiles = planesInFiles
                    defer {
                        engine.planesInFiles = false
                        // The render's working planes stay pooled; let them go before the print is finished.
                        NSLog("SpektraLab export: trimmed %d MB from the engine pool", engine.trimPool() >> 20)
                    }
                    try engine.solve(placement: place)
                    return try engine.renderBitmap(tier: "full", reprint: false, colorSpace: space.cgColorSpace)
                }
            }

            // 无胶片: the system's own rendering of the original stands in for the engine's print.
            var plainImage: CGImage?
            var rendered: RenderedBitmap?
            if noFilm {
                stage(String(localized: "原图（无胶片）"))
                let tag = space.cgColorSpace ?? Layer2Renderer.previewSpace
                let edge = cap ?? Int.max
                plainImage = try await Task.detached(priority: .userInitiated) {
                    try Self.plainPicture(data, maxLongEdge: edge, crop: frameCrop, space: tag, typeHint: hint)
                }.value
            } else {
                do { rendered = try await develop(cap) } catch where error.localizedDescription.localizedCaseInsensitiveContains("memory") {
                    // The figures are for phones like the ones measured; on another the GPU may still run out. Half the
                    // pixels then, rather than no picture.
                    let smaller = Int(Double(cap ?? long) * 0.7)
                    guard smaller >= 2048 else { throw error }
                    NSLog("SpektraLab export: %@; again at %d px", error.localizedDescription, smaller)
                    cap = smaller; shrunkForMemory = true
                    rendered = try await develop(cap)
                }
            }
            // Enable HDR: the export session's own curve (the same medium as the page's), asked on its queue.
            var hdrCurve: HDRSessionCurve?
            if !noFilm, recipe.hdr == true, options.format == .jpeg || options.format == .heif, HDRGainMap.supported {
                hdrCurve = try? HDRSessionCurve.parse(await engine.perform { try engine.hdrCurve() })
                NSLog("SpektraLab export: HDR curve %@", hdrCurve == nil ? "refused" : "ok")
            }

            var cgImage = plainImage ?? rendered!.cgImage
            let bitmap = (width: cgImage.width, height: cgImage.height)
            plainImage = nil
            rendered = nil
            // The full-size session goes back to the small preview one before 后期 and the encoding need its room (at
            // 25 MP the app was killed while encoding). The print's rows are its own and stay.
            if noFilm { reopened = true } else if let frame {
                stage(String(localized: "释放全尺寸会话"))
                try await loadFrame(frame)
                reopened = true
            }
            if recipe.finishActive, let layer2 = Layer2Renderer.shared {
                stage(String(localized: "后期"))
                let tag = space.cgColorSpace ?? Layer2Renderer.previewSpace
                let look = adjustments, locals = recipe.finishLocals
                var print: CGImage? = cgImage
                let copy = try await Task.detached(priority: .userInitiated) { [print] in try layer2.source(print!, space: tag) }.value
                cgImage = try Layer2Renderer.image(of: copy, space: tag)
                print = nil                                    // the engine's rows, before the pass takes its own
                try await engine.perform { _ = engine.trimPool() }
                cgImage = try await Task.detached(priority: .userInitiated) {
                    try layer2.image(copy, look, locals: locals, space: tag, midGrey: space.midGrey)
                }.value
            }
            let allMarks = watermarkShelf.resolved(recipe.watermarks)
            let marks = noFilm ? allMarks : Watermark.finished(allMarks)
            if !marks.isEmpty {
                stage(String(localized: "水印"))
                let picture = cgImage
                cgImage = await Task.detached(priority: .userInitiated) { Watermark.composite(picture, marks) }.value
            }
            stage(String(localized: "编码 \(options.format.title) \(bitmap.width)×\(bitmap.height)"))
            let source: Data? = options.keepMetadata ? data : nil
            var gainMap: HDRGainMap.Attachment?
            if isSlideHDR, reopened, options.format == .jpeg || options.format == .heif, HDRGainMap.supported,
               let engine = self.engine {
                // A slide: the ratio of its two renditions on the (reopened) preview session, at the preview's size.
                stage(String(localized: "HDR 增益图（反转片）"))
                if let pair = try? await engine.perform({ () -> (CGImage, CGImage) in
                    let s = try engine.renderBitmap(tier: "live", reprint: true).cgImage
                    _ = try engine.setParams(HDRSlide.renditionDelta)
                    defer { _ = try? engine.setParams(HDRSlide.restoreDelta) }
                    return (s, try engine.renderBitmap(tier: "live", reprint: true).cgImage)
                }) {
                    gainMap = await Task.detached(priority: .userInitiated) {
                        HDRSlide.gainPlane(sdr: pair.0, hdr: pair.1).flatMap(HDRSlide.attachment)
                    }.value
                }
            }
            if gainMap == nil, let hdrCurve {
                stage(String(localized: "HDR 增益图"))
                let picture = cgImage
                gainMap = await Task.detached(priority: .userInitiated) { HDRExport.attachment(for: picture, curve: hdrCurve) }.value
            }
            let url = try await Self.write(cgImage, options: options, source: source, type: hint, gainMap: gainMap, name: exportFileName(options))
            if let map = gainMap, let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
                let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
                NSLog("SpektraLab export: gain map %dx%d written %@, depth %@", map.map.width, map.map.height,
                      HDRGainMap.present(in: src) ? "yes" : "NO", String(describing: props?[kCGImagePropertyDepth] ?? "?"))
            }

            let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            NSLog("SpektraLab export: %d bytes, estimate %lld, %@ q%.2f %dx%d", bytes, exportEstimate?.bytes ?? -1,
                  options.format.rawValue, options.quality, bitmap.width, bitmap.height)
            let size = ExportSheet.format(bytes: Int64(bytes))
            switch options.destination {
            case .photos:
                stage(String(localized: "保存到相册"))
                let assetID = try await PhotoLibrary.saveImage(at: url)
                if let id = editingPhotoID, let i = library.firstIndex(where: { $0.id == id }) {
                    library[i].exportedAt = Date()
                    if let assetID {
                        library[i].exportedAssetID = assetID
                        library[i].exportedLook = exportLookKey(recipe: recipe, crop: crop.isIdentity ? nil : crop)
                    }
                    saveLibraryManifest()
                }
                doneText = String(format: String(localized: "已导出 %d×%d · %@ 到相册"),
                                  bitmap.width, bitmap.height, size) + (shrunkForMemory ? String(localized: "（内存不够，已缩小）") : "")
                if let replacing {
                    stage(String(localized: "删除旧成片"))
                    if await !PhotoLibrary.removePrints([replacing]) { doneText! += String(localized: "（旧的成片没有删除）") }
                }
            case .files:
                shareURL = url
                doneText = String(format: String(localized: "已生成 %d×%d · %@"),
                                  bitmap.width, bitmap.height, size) + (shrunkForMemory ? String(localized: "（内存不够，已缩小）") : "")
            }
            NSLog("SpektraLab export: done in %.1fs", Date().timeIntervalSince(started))
        } catch {
            failure = words(error)
            NSLog("SpektraLab export: FAILED %@", error.localizedDescription)
        }

        if let failure {
            state = .failed(failure)
            statusText = String(localized: "导出失败")
            if !batchExporting {
                withAnimation(.labRoom) { exportNotice = ExportNotice(ok: false, text: String(localized: "导出失败：\(failure)")) }
            }
        } else if let doneText {
            state = .ready
            statusText = doneText
            // Said on the page once the modal goes (a share sheet says it itself): without it, the modal simply
            // vanished and an export read as a crash (the owner, 2026-11-27).
            // Not in a batch: that runs headless and says its own count on the wall.
            if shareURL == nil, !batchExporting { withAnimation(.labRoom) { exportNotice = ExportNotice(ok: true, text: doneText) } }
        }
        // Back to the sRGB preview session, the same way a film change does.
        // Without it the next preview would come from the full-size export
        // session in the export's colour space.
        exporting = false
        if !reopened { reopenAndRender() }
        if let shareURL {
            let file = ExportedFile(url: shareURL)
            exportedFile = file
            ShareController.present(url: shareURL) { [weak self] in
                self?.finishSharing(file)
            }
        }
    }

    // MARK: - export size estimate

    /// The open original, as a key (its bytes' count and the photo).
    var identityOfOriginal: String { "\(editingPhotoID?.uuidString ?? "")|\(originalData?.count ?? 0)" }

    /// The original as the export decodes it, before the crop and the gate cut it: as large as the chosen size and the
    /// memory allow.
    private func exportSource() -> (width: Int, height: Int)? {
        guard let originalData, let original = ExportWriter.pixelSize(of: originalData) else { return nil }
        guard let cap = exportEdge(original: original) else { return original }
        let k = Double(cap) / Double(max(original.width, original.height))
        return (Int((Double(original.width) * k).rounded()), Int((Double(original.height) * k).rounded()))
    }

    /// The long edge memory and the chosen size hold the export's decode to; nil: the original's own.
    func exportEdge(original: (width: Int, height: Int)) -> Int? {
        [exportMemory(original: original).longEdge(of: max(original.width, original.height)),
         exportSizeCap(original: original, options: exportOptions)].compactMap { $0 }.min()
    }

    /// What the crop and the film gate leave of a source this size.
    func exportOutputSize(source: (width: Int, height: Int)) -> (width: Int, height: Int) {
        let size = crop.shownSize(source: CGSize(width: source.width, height: source.height))
        guard filmBorderEnabled else { return size }
        let crop = ImageDecoder.centerCrop(width: size.width, height: size.height, targetAspect: filmCropAspect)
        return (crop.width, crop.height)
    }

    /// The finished print of a source this size: that, with the film edge's rebate round it. The rebate's width is the
    /// camera body's, so the open photo's own preview says it; before one is drawn, the gate's usual share.
    func exportPrintSize(source: (width: Int, height: Int)) -> (width: Int, height: Int) {
        let size = exportOutputSize(source: source)
        guard filmBorderEnabled else { return size }
        let area = selectedGate.canvasRatio.squareRoot()
        let k = editor.printScale ?? CGSize(width: area, height: area)
        return (Int((Double(size.width) * k.width).rounded()), Int((Double(size.height) * k.height).rounded()))
    }

    /// The longest picture the GPU holds: 16 384 px on every phone here, 8192 in the simulator.
    private static let textureEdge = MTLCreateSystemDefaultDevice()?.supportsFamily(.apple3) == true ? 16384 : 8192

    /// The source long edge the chosen export size (`ExportOptions.size`) asks for, or the GPU can hold; nil = full size.
    func exportSizeCap(original: (width: Int, height: Int), options: ExportOptions) -> Int? {
        let held = max(original.width, original.height) > Self.textureEdge ? Self.textureEdge : nil
        guard let size = options.size else { return held }
        let out = exportPrintSize(source: original)
        let k = size.scale(width: out.width, height: out.height)
        guard k < 0.999 else { return held }
        return min(held ?? .max, max(ExportSize.smallestEdge, Int((Double(max(original.width, original.height)) * k).rounded())))
    }

    /// The original's own size and what the export makes of it at full size (the 尺寸 page's lines).
    var exportFullOutputSize: (width: Int, height: Int)? {
        guard let originalData, let o = ExportWriter.pixelSize(of: originalData) else { return nil }
        return exportPrintSize(source: o)
    }

    /// The original's own pixel count when the memory cap makes the export smaller than asked, else nil.
    var exportCappedFromMegapixels: Double? {
        guard let originalData, let o = ExportWriter.pixelSize(of: originalData),
              let memory = exportMemory(original: o).longEdge(of: max(o.width, o.height)),
              memory < (exportSizeCap(original: o, options: exportOptions) ?? Int.max) else { return nil }
        return Double(o.width * o.height) / 1_000_000
    }

    /// The file's name for the photo being exported (`ExportOptions.naming`), nil = the default.
    func exportFileName(_ options: ExportOptions) -> String? {
        guard let naming = options.naming, let context = exportNamingContext() else { return nil }
        return naming.name(context)
    }

    /// What the open photo's file name is made of; nil with none open.
    func exportNamingContext() -> ExportNaming.Context? {
        guard let photo = editingPhoto else { return nil }
        let r = recipe
        let noFilm = r.noFilm == true
        return .init(original: photo.name, film: noFilm ? "" : filmName(for: r.filmStock),
                     paper: !noFilm && isPrinted(r) ? filmName(for: r.printStock) : "", date: Date())
    }

    /// The file's size for the current options: parts of the picture made as the export makes it, encoded, and scaled by the
    /// pixels.
    func refreshExportEstimate() {
        estimateTask?.cancel()
        guard let source = exportSource() else { exportEstimate = nil; return }
        let options = exportOptions, size = exportPrintSize(source: source), picture = exportOutputSize(source: source)
        exportEstimate = ExportEstimate(width: size.width, height: size.height, options: options)
        let key = "\(identityOfOriginal)|\(source.width)|\(options.colorSpace.rawValue)|\(editor.printScale?.width ?? 0)|" + exportLookKey(recipe: recipe, crop: crop)
        // The edge is measured from the canvas: wait for a picture that has it (`ExportSheet` asks again then).
        if filmBorderEnabled, editor.printScale == nil { return }
        estimateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            let started = Date()
            if estimateTiles?.key != key {
                estimateTiles = nil
                // No room for a LibRaw photograph's whole: the canvas's picture then, which is only nearly as dear.
                guard let made = await exportTiles(source, options) ?? canvasImage(), !Task.isCancelled else { return }
                var edge: ExportWriter.FilmEdge?
                if filmBorderEnabled, let engine, let print = canvasImage(), let gates = try? await engine.perform({ try engine.gates() }) {
                    edge = .init(print: print, gates: gates, grain: params["grain_amount"] ?? 1)
                }
                guard !Task.isCancelled else { return }
                estimateTiles = (key, made, edge)
            }
            guard let (_, tiles, edge) = estimateTiles else { return }
            let scale = edge.map { Double(max(size.width, size.height)) / Double(max($0.print.width, $0.print.height)) } ?? 1
            // shortcut: a slide's own gain map (preview-size) and the map over the film edge are left out, count them if they show.
            let curve = options.format.usesQuality && !isSlideHDR ? hdrAnswer?.curve : nil
            let (bytes, rebate) = await Task.detached(priority: .userInitiated, operation: {
                GPUWork.run {
                    let map = curve.flatMap {
                        HDRExport.attachment(for: tiles, curve: $0, scaledDown: HDRExport.subsample(
                            width: size.width, height: size.height, freeBytes: Int(os_proc_available_memory())))
                    }
                    return (ExportWriter.encodedSize(tiles, options: options, gainMap: map) ?? ExportWriter.encodedSize(tiles, options: options),
                            edge?.bytes(scaledBy: scale, options: options))
                }
            }).value
            guard let bytes, !Task.isCancelled else { return }
            let each = Double(bytes) / Double(tiles.width * tiles.height), pixels = Double(picture.width * picture.height)
            exportEstimate?.bytes = Int64(each * pixels + (rebate ?? 0))
            NSLog("SpektraLab estimate: %.3f B/px on %dx%d + edge %.0f (x%.2f) → %lld for %dx%d, %.0f ms", each, tiles.width, tiles.height,
                  rebate ?? 0, scale, exportEstimate?.bytes ?? 0, size.width, size.height, Date().timeIntervalSince(started) * 1000)
        }
    }

    /// Tiles of the picture the export writes, at its size. What a pixel costs there no formula told from the preview's:
    /// the grain is finer, the photograph's detail sparser (−59…+105 % off, 7 films on 6 photos, 2026-12-25).
    private func exportTiles(_ source: (width: Int, height: Int), _ options: ExportOptions) async -> CGImage? {
        guard let scene = filmScene() else { return nil }
        let edge = max(source.width, source.height), space = options.colorSpace, tag = space.cgColorSpace ?? Layer2Renderer.previewSpace
        var print: CGImage?
        if recipe.noFilm == true {
            print = try? await Task.detached(priority: .userInitiated) {
                try Self.plainPicture(scene.data, maxLongEdge: edge, crop: scene.crop, space: tag, typeHint: scene.hint, tiles: true)
            }.value
        } else if let plate = try? await Task.detached(priority: .userInitiated, operation: {
            if let tiles = try? scene.tiles(edge) { return try ZoomPlate(tiles) }
            // LibRaw's photographs come whole or not at all.
            guard let whole = ExportWriter.pixelSize(of: scene.data), Self.plateEdge(width: whole.width, height: whole.height) == nil else {
                throw DecodeError.unreadable("no room for the whole photo")
            }
            return try ZoomPlate(scene.frame(edge)).mosaic()
        }).value {
            var delta = currentOpenDelta()
            delta["output_color_space"] = .string(space.engineName)
            delta["overscan_active"] = .bool(false)
            // As many pixels to the film's millimetre as the export has.
            let whole = exportOutputSize(source: source), mm = delta["film_format_mm"]?.doubleValue ?? 36
            delta["film_format_mm"] = .number(max(3, mm * Double(max(plate.width, plate.height)) / Double(max(whole.width, whole.height, 1))))
            let made = try? await engine?.developPart(of: (plate.width, plate.height), keep: nil, params: delta, rows: true,
                                                      pixels: { try plate.read($0, step: 1) })
            if case .rows(let rows)? = made?.picture { print = try? Layer2Renderer.image(of: rows, space: tag) }
        }
        guard let print, recipe.finishActive, let layer2 = Layer2Renderer.shared else { return print }
        let look = adjustments
        return try? await Task.detached(priority: .userInitiated) {
            try layer2.image(layer2.source(print, space: tag), look, space: tag, midGrey: space.midGrey)
        }.value
    }

    /// The share sheet closed; the temporary file is no longer needed.
    func finishSharing(_ file: ExportedFile) {
        try? FileManager.default.removeItem(at: file.url)
        if exportedFile?.id == file.id { exportedFile = nil }
    }
}
