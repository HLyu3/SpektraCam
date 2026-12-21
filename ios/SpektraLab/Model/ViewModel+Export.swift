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

extension ViewModel {
    // MARK: - exporting


    /// Export the print at the source's full resolution.
    ///
    /// The export opens its own full-size session in the chosen output space,
    /// so afterwards the preview session is reopened in sRGB: the canvas is
    /// tagged sRGB, and leaving a P3 or ProPhoto session behind would make
    /// every later preview look wrong.
    /// The long edge a full-size export can afford, nil when the original fits.
    ///
    /// Measured on the iPhone 17 Pro Max (engine 2.4.0), from about 3.1 GB free at the start:
    /// 25.6 MP succeeded; 40.7 MP (2.1 GB left once the engine held the source) and 48.8 MP
    /// (1.9 GB left) were killed in the full-size render. That is 90–100 bytes a pixel in all;
    /// 110 keeps a margin, which lands a 48 MP original at about 25 MP. A free developer account
    /// cannot ask for the larger memory limit.
    /// `striped` false (a film edge: the engine's overscan cannot render in bands) costs more a pixel. Measured
    /// 2026-11-27 on the 17 Pro Max: a 20.8 MP frame with the film edge used 2718 MB at its lowest — 137 bytes a source
    /// pixel (the rebate adds ~50 % of picture); 165 keeps ~20 % in hand for gates with a wider rebate.
    /// DEBUG (`_EDGE_STRIPED=1`): render a film-edge export striped, to measure its memory on the phone.
    nonisolated(unsafe) static var edgeStriped = false

    static func exportLongEdgeCap(for data: Data, striped: Bool = true) -> Int? {
        guard let size = ExportWriter.pixelSize(of: data) else { return nil }
        let pixels = Double(size.width) * Double(size.height)
        let budget = Double(os_proc_available_memory()) - 400 * 1_048_576
        let affordable = max(budget, 0) / (striped ? 110 : 165)
        guard pixels > affordable, affordable > 0 else { return nil }
        let long = Double(max(size.width, size.height))
        return max(1024, Int(long * (affordable / pixels).squareRoot()))
    }

    /// What the editor says when an export ends (a capsule for a few seconds).
    struct ExportNotice: Equatable { let ok: Bool; let text: String; let id = UUID() }

    /// The look a print is developed with, as a key: the recipe and the crop. Equal keys = the same print.
    func exportLookKey(recipe: PhotoRecipe, crop: FrameCrop?) -> String {
        struct Look: Encodable { let recipe: PhotoRecipe; let crop: FrameCrop? }
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(Look(recipe: recipe, crop: crop)).base64EncodedString()) ?? ""
    }

    /// The editor's photo already has a print in Photos: whether its look changed since. Nil when there is none
    /// (never exported, or deleted from Photos — read access permitting; without it the print is assumed there).
    /// The batch export's question: of these photos, which already have a print in Photos (`previousPrint`'s test),
    /// and how many of those were changed since.
    func previousPrints(of ids: [UUID]) -> (count: Int, changed: Int) {
        let photos = library.filter { ids.contains($0.id) && $0.exportedAssetID != nil }
        let full = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
        let alive = photos.filter { p in
            !full || PHAsset.fetchAssets(withLocalIdentifiers: [p.exportedAssetID!], options: nil).count > 0
        }
        let changed = alive.filter { $0.exportedLook != exportLookKey(recipe: $0.recipe, crop: $0.crop) }.count
        return (alive.count, changed)
    }

    func previousPrint() -> (assetID: String, changed: Bool)? {
        guard let photo = editingPhoto, let asset = photo.exportedAssetID else { return nil }
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
           PHAsset.fetchAssets(withLocalIdentifiers: [asset], options: nil).count == 0 { return nil }
        let now = exportLookKey(recipe: currentRecipe, crop: crop.isIdentity ? nil : crop)
        return (asset, photo.exportedLook != now)
    }

    /// `replacing`: a print of this photo already in Photos, moved to Recently Deleted once the new one is saved.
    func export(toPhotos: Bool = false, replacing: String? = nil) async {
        guard !exporting else { return }
        guard let engine, let originalData else {
            statusText = String(localized: "还没有可导出的照片")
            return
        }
        exporting = true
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
        defer {
            let low = watch.stop()
            NSLog("SpektraLab export: memory start %d MB, lowest %d MB, used %d MB, %@", startFree, low, startFree - low,
                  filmBorderEnabled && !Self.edgeStriped ? "unstriped (film edge)" : (filmBorderEnabled ? "striped (film edge)" : "striped"))
        }
        var shareURL: URL?
        var reopened = false

        do {
            let data = originalData
            let hint = originalTypeHint
            let cropAspect = filmBorderEnabled ? filmCropAspect : nil
            let frameCrop = crop
            let gains = recipe.sceneBalance, repairs = recipe.repairs
            let memoryCap = Self.exportLongEdgeCap(for: data, striped: !filmBorderEnabled)
            if let memoryCap { NSLog("SpektraLab export: memory caps the long edge at %d px", memoryCap) }
            // The chosen size (导出尺寸) and the memory's, whichever is smaller; "shrunk" is said only for the memory's.
            let sizeCap = ExportWriter.pixelSize(of: data).flatMap { exportSizeCap(original: $0, options: options) }
            let shrunkForMemory = memoryCap != nil && memoryCap! < (sizeCap ?? Int.max)
            let cap = [memoryCap, sizeCap].compactMap { $0 }.min()
            let noFilm = recipe.noFilm == true
            var decoded: DecodedFrame? = noFilm ? nil : try await Task.detached(priority: .userInitiated) {
                if frameCrop.isIdentity && repairs == nil {
                    return try ImageDecoder.decode(data: data,
                                                   maxLongEdge: cap,
                                                   typeHint: hint,
                                                   targetAspect: cropAspect).balanced(gains)
                }
                // The user's crop first, then the gate's: two full-size frames live for a moment.
                let cut = try ImageDecoder.decode(data: data, maxLongEdge: cap,
                                                  typeHint: hint).healed(repairs).applying(frameCrop).balanced(gains)
                return cropAspect.map { cut.centerCropped(toTargetAspect: $0) } ?? cut
            }.value
            decoded = decoded?.burned(Watermark.film(watermarkShelf.resolved(recipe.watermarks))).exposedLocally(recipe.filmLocals)
            if let decoded { stage(String(localized: "全尺寸渲染 \(decoded.width)×\(decoded.height)")) }

            var exportDelta = currentOpenDelta()
            exportDelta["output_color_space"] = .string(options.colorSpace.engineName)
            exportDelta["output_cctf_encoding"] = .bool(true)
            // Engine 2.x: the striped executor renders the full-size frame band by band (bit-identical,
            // RFC-020 §6) and skips the disk checkpoint; unstriped, a 25 MP export was jetsam-killed mid-render.
            // The film edge (overscan) is not rendered in bands yet (engine error -5): whole, with a smaller cap.
            // The engine can now band the film edge too (iOS patch, bit-identical on the Mac); whether that is lighter
            // on the phone is not measured yet: DEBUG hook `_EDGE_STRIPED=1` tries it, the memory line says.
            exportDelta["striped"] = .bool(!filmBorderEnabled || Self.edgeStriped)
            let openDelta = exportDelta
            let space = options.colorSpace

            // 无胶片: the system's own rendering of the original stands in for the engine's print.
            var plainImage: CGImage?
            if noFilm {
                stage(String(localized: "原图（无胶片）"))
                let tag = space.cgColorSpace ?? Layer2Renderer.previewSpace
                let edge = cap ?? Int.max
                plainImage = try await Task.detached(priority: .userInitiated) {
                    try Self.plainPicture(data, maxLongEdge: edge, crop: frameCrop, space: tag, typeHint: hint)
                }.value
            }
            // The engine copies the pixels it keeps during `open`, so the float frame (~600 MB at
            // 48 MP) is let go right after it, before the full-size render needs the room.
            if !noFilm { try await engine.perform { [full = decoded!] in
                try full.pixels.withUnsafeBufferPointer { buffer in
                    guard let base = buffer.baseAddress else {
                        throw EngineError.failed(status: -1, message: String(localized: "解码结果为空"))
                    }
                    _ = try engine.open(pixels: EnginePixels(
                        data: base,
                        width: full.width,
                        height: full.height), params: openDelta)
                }
            }
            }
            decoded = nil
            if !noFilm { stage(String(localized: "引擎已载入原图")) }
            let place = recipe.placesAutomatically
            var rendered: RenderedBitmap? = noFilm ? nil : try await engine.perform {
                try engine.solve(placement: place)
                let bitmap = try engine.renderBitmap(tier: "full", reprint: false,
                                                     colorSpace: space.cgColorSpace)
                // The striped render's working buffers stay pooled; let them go before the copy below.
                let freed = engine.trimPool()
                NSLog("SpektraLab export: trimmed %d MB from the engine pool", freed >> 20)
                return bitmap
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
            // Memory (iPhone, 25 MP): the full-size session holds ~1.8 GB until the engine
            // reopens. Copy the print out (16-bit, ~200 MB), let the session go back to the
            // small preview one, and only then run 后期 and encode — with all of it held at
            // once the app was killed while encoding.
            if let layer2 = Layer2Renderer.shared {
                stage(String(localized: "复制成片"))
                let tag = space.cgColorSpace ?? Layer2Renderer.previewSpace
                let engineImage = cgImage
                var copy: Layer2Source? = try await Task.detached(priority: .userInitiated) {
                    try layer2.source(engineImage, space: tag)
                }.value
                cgImage = try Layer2Renderer.image(of: copy!, space: tag)
                rendered = nil
                decoded = nil
                stage(String(localized: "释放全尺寸会话"))
                if let frame { try await loadFrame(frame); reopened = true }
                let look = adjustments, locals = recipe.finishLocals
                if recipe.finishActive {
                    stage(String(localized: "后期"))
                    let source = copy!
                    cgImage = try await Task.detached(priority: .userInitiated) {
                        try layer2.image(source, look, locals: locals, space: tag, midGrey: space.midGrey)
                    }.value
                }
                copy = nil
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
            let url = try await Self.write(cgImage, options: options, source: source, gainMap: gainMap, name: exportFileName(options))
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
                if let replacing, replacing != assetID {
                    stage(String(localized: "删除旧成片"))
                    _ = await PhotoLibrary.deleteAsset(replacing)
                }
                doneText = String(format: String(localized: "已导出 %d×%d · %@ 到相册"),
                                  bitmap.width, bitmap.height, size) + (shrunkForMemory ? String(localized: "（内存不够，已缩小）") : "")
            case .files:
                shareURL = url
                doneText = String(format: String(localized: "已生成 %d×%d · %@"),
                                  bitmap.width, bitmap.height, size) + (shrunkForMemory ? String(localized: "（内存不够，已缩小）") : "")
            }
            NSLog("SpektraLab export: done in %.1fs", Date().timeIntervalSince(started))
        } catch {
            failure = error.localizedDescription
            NSLog("SpektraLab export: FAILED %@", failure ?? "")
        }

        if let failure {
            state = .failed(failure)
            statusText = String(localized: "导出失败")
            if !batchExporting {
                withAnimation(.snappy) { exportNotice = ExportNotice(ok: false, text: String(localized: "导出失败：\(failure)")) }
            }
        } else if let doneText {
            state = .ready
            statusText = doneText
            // Said on the page once the modal goes (a share sheet says it itself): without it, the modal simply
            // vanished and an export read as a crash (the owner, 2026-11-27).
            // Not in a batch: that runs headless and says its own count on the wall.
            if shareURL == nil, !batchExporting { withAnimation(.snappy) { exportNotice = ExportNotice(ok: true, text: doneText) } }
        }
        // Back to the sRGB preview session, the same way a film change does.
        // Without it the next preview would come from the full-size export
        // session in the export's colour space.
        NSLog("SpektraLab export: reopening preview session")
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

    /// The pixel size the export will have: the original's full size, cut to
    /// the film gate when the film edge is on, exactly as `export()` decodes.
    /// The size the export will really have: crop, film gate, and the memory cap.
    func exportPixelSize() -> (width: Int, height: Int)? {
        guard let originalData,
              let original = ExportWriter.pixelSize(of: originalData) else { return nil }
        var full = original
        // The decoder scales the source to the cap before the crop and the gate cut it.
        let caps = [Self.exportLongEdgeCap(for: originalData, striped: !filmBorderEnabled),
                    exportSizeCap(original: original, options: exportOptions)].compactMap { $0 }
        if let cap = caps.min() {
            let k = Double(cap) / Double(max(original.width, original.height))
            full = (Int((Double(original.width) * k).rounded()), Int((Double(original.height) * k).rounded()))
        }
        return exportOutputSize(source: full)
    }

    /// What the crop and the film gate leave of a source this size.
    func exportOutputSize(source: (width: Int, height: Int)) -> (width: Int, height: Int) {
        let size = crop.outputSize(source: CGSize(width: source.width, height: source.height))
        guard filmBorderEnabled else { return size }
        let crop = ImageDecoder.centerCrop(width: size.width, height: size.height, targetAspect: filmCropAspect)
        return (crop.width, crop.height)
    }

    /// The source long edge the chosen export size (`ExportOptions.size`) asks for; nil = full size.
    /// shortcut: measured on the picture without the film edge, so a print with its rebate comes out that much larger;
    /// exact would mean resizing the finished bitmap in each of its bit depths.
    func exportSizeCap(original: (width: Int, height: Int), options: ExportOptions) -> Int? {
        guard let size = options.size else { return nil }
        let out = exportOutputSize(source: original)
        let k = size.scale(width: out.width, height: out.height)
        guard k < 0.999 else { return nil }
        return max(ExportSize.smallestEdge, Int((Double(max(original.width, original.height)) * k).rounded()))
    }

    /// The original's own size and what the export makes of it at full size (the 尺寸 page's lines).
    var exportFullOutputSize: (width: Int, height: Int)? {
        guard let originalData, let o = ExportWriter.pixelSize(of: originalData) else { return nil }
        return exportOutputSize(source: o)
    }

    /// The original's own pixel count when the memory cap makes the export smaller than asked, else nil.
    var exportCappedFromMegapixels: Double? {
        guard let originalData, let o = ExportWriter.pixelSize(of: originalData),
              let memory = Self.exportLongEdgeCap(for: originalData, striped: !filmBorderEnabled),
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
        let scanned = noFilm || catalog.isSlide(r.filmStock)
        return .init(original: photo.name, film: noFilm ? "" : filmName(for: r.filmStock),
                     paper: scanned ? "" : filmName(for: r.printStock), date: Date())
    }

    /// Re-estimate for the current options. Encodes the live preview with the
    /// chosen format and quality and scales the bytes by pixel count.
    func refreshExportEstimate() {
        estimateTask?.cancel()
        guard let engine, let size = exportPixelSize() else {
            exportEstimate = nil
            return
        }
        let options = exportOptions
        exportEstimate = ExportEstimate(width: size.width, height: size.height, options: options)
        let identity = renderIdentity
        estimateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self else { return }
            let preview: CGImage
            if let cached = self.estimatePreview, cached.identity == identity {
                preview = cached.image
            } else {
                guard let shown = await self.estimateSource(engine) else { return }
                self.estimatePreview = (identity, shown)
                preview = shown
            }
            guard !Task.isCancelled else { return }
            // A pixel at full size does not cost what a preview pixel does. A film print's grain is drawn at the
            // film's scale, so the full size resolves it into finer, costlier noise: measured on the 17 Pro Max
            // (2026-12-10, 3 films, HEIF + JPEG), a lossy pixel cost scale^0.22 (0.13…0.29) of a preview one; a
            // 16-bit TIFF the same. Without grain the original decides: its full-resolution tiles against its own
            // preview-sized picture (`detailRatio`, once per photo; within +7…+17 % on HEIF / JPEG).
            // (A running per-format calibration used to correct this; learned on one photo it threw the next off by
            // up to 75 %.)
            let pixels = Double(size.width * size.height), samplePixels = Double(preview.width * preview.height)
            let grainy = self.recipe.noFilm != true && (self.recipe.params[FilmParam.grainAmount.key] ?? 1) > 0
            let ratioKey = "\(identityOfOriginal)|\(options.format.rawValue)|\(options.quality)"
            let data = grainy ? nil : self.originalData
            let known = self.estimateRatio?.key == ratioKey ? self.estimateRatio?.value : nil
            // A lossless 无胶片 export is the original as Core Image develops it, so its tiles say it directly. (Lossy
            // ones stay with `detailRatio`: tiles put a pair's HEIF at −27 %, the ratio within 0…+17 %.)
            let plainScale: Double? = self.recipe.noFilm == true && !options.format.usesQuality ? data.flatMap(ExportWriter.pixelSize(of:)).map { o in
                let out = self.crop.outputSize(source: CGSize(width: o.width, height: o.height))
                return min(1, (pixels / Double(max(1, out.width * out.height))).squareRoot())
            } : nil
            let measured = await Task.detached(priority: .userInitiated) { () -> (Int, Double)? in
                guard let sample = ExportWriter.encodedSize(preview, options: options) else { return nil }
                if let plainScale, let data, let perPixel = ExportWriter.plainBytesPerPixel(data, scale: plainScale, options: options) {
                    return (sample, perPixel * samplePixels / Double(sample))   // ratio that turns the sample into it
                }
                if grainy { return (sample, options.format.usesQuality ? pow(pixels / samplePixels, 0.22) : 1) }
                return (sample, known ?? data.flatMap { ExportWriter.detailRatio($0, options: options) } ?? 1)
            }.value
            guard !Task.isCancelled, let (sampleBytes, ratio) = measured, sampleBytes > 0 else { return }
            if !grainy, plainScale == nil { self.estimateRatio = (ratioKey, ratio) }
            var estimate = ExportEstimate(width: size.width, height: size.height, options: options)
            estimate.bytes = Int64(Double(sampleBytes) * pixels / samplePixels * ratio)
            if self.exportOptions == options {
                self.exportEstimate = estimate
            }
            NSLog("SpektraLab estimate: sample %d bytes at %dx%d, ratio %.3f → %lld for %dx%d",
                  sampleBytes, preview.width, preview.height, ratio, estimate.bytes ?? 0, size.width, size.height)
        }
    }

    /// The picture the estimate encodes: what the editor shows — 后期 and its local layers on it, or the original as
    /// the system renders it under 无胶片. (The engine's bare print was encoded before: under 无胶片 a grainy film print
    /// the export never makes, and the figure came out several times too large.)
    func estimateSource(_ engine: SpektraEngine) async -> CGImage? {
        if let source = layer2Source, let layer2 = Layer2Renderer.shared {
            let look = previewAdjustments, locals = recipe.finishLocals
            return try? await Task.detached(priority: .userInitiated) {
                try layer2.image(source, look, locals: locals, space: Layer2Renderer.previewSpace)
            }.value
        }
        if recipe.noFilm == true, let data = originalData {
            let edge = ImageDecoder.previewLongEdge, c = crop, hint = originalTypeHint
            return try? await Task.detached(priority: .userInitiated) {
                try Self.plainPicture(data, maxLongEdge: edge, crop: c, space: Layer2Renderer.previewSpace, typeHint: hint)
            }.value
        }
        return try? await engine.perform { try engine.renderBitmap(tier: "live", reprint: true) }.cgImage
    }

    /// The share sheet closed; the temporary file is no longer needed.
    func finishSharing(_ file: ExportedFile) {
        try? FileManager.default.removeItem(at: file.url)
        if exportedFile?.id == file.id { exportedFile = nil }
    }
}
