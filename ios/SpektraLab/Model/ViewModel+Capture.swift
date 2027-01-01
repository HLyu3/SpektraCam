//  ViewModel+Capture.swift — camera shots: developing them as they are taken, the camera, the viewfinder's film look.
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
import simd

extension ViewModel {
    /// Develop this shot with its look, in the app, after the ones before it: its wall thumbnail and the 3072 px
    /// develop the viewer, the light table and the editor's first picture read. Nothing goes to Photos (the owner,
    /// 2026-11-17: exporting every shot was slow; 导出 is a choice).
    func queueDevelop(_ id: UUID) {
        note(undeveloped: [id])
        enqueue(id)
    }

    private func enqueue(_ id: UUID) {
        if !developQueue.contains(id) { developQueue.append(id) }       // its turn takes the look it has then
        developingIDs.insert(id)
        developPending = developQueue.count + (developRunning ? 1 : 0)
        guard !developRunning else { return }
        developRunning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            while !self.developQueue.isEmpty {
                // One engine: wait for the editor, a photo opening, an export or a batch to be done with it.
                while self.editingPhotoID != nil || self.batchExporting || self.exporting || self.libraryBusy != nil {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
                let id = self.developQueue.removeFirst()
                self.developPending = self.developQueue.count + 1
                NSLog("SpektraLab develop: %@ (%d waiting)", id.uuidString, self.developQueue.count)
                await self.developForViewing(id)
                if !self.developQueue.contains(id) { self.developingIDs.remove(id) }
            }
            self.developRunning = false
            self.developPending = 0
            self.developingIDs = []
        }
    }

    private static let undevelopedKey = "SpektraLab.undeveloped"

    /// Notes the photos whose wall picture is older than their look, until it is made: iOS may end the app first.
    func note(undeveloped ids: [UUID], _ waiting: Bool = true) {
        let ids = ids.map(\.uuidString)
        let kept = (UserDefaults.standard.stringArray(forKey: Self.undevelopedKey) ?? []).filter { !ids.contains($0) }
        UserDefaults.standard.set(waiting ? kept + ids : kept, forKey: Self.undevelopedKey)
    }

    /// The develops the last run of the app did not get to: one more try each. They are noted again only as the app is left
    /// (`sceneWentToBackground`), so a photo that brings the app down does it once more, not at every launch.
    func resumeDevelops() {
        #if DEBUG
        if DebugHooks.scratchLibrary != nil { return }      // the owner's notes stay for the owner's library
        #endif
        let noted = (UserDefaults.standard.stringArray(forKey: Self.undevelopedKey) ?? []).compactMap(UUID.init)
        UserDefaults.standard.removeObject(forKey: Self.undevelopedKey)
        noted.filter(Set(library.map(\.id)).contains).forEach(enqueue)
    }

    /// One develop at the large size (3072 px): kept as the large develop and, scaled, as the wall's thumbnail.
    func developForViewing(_ id: UUID) async {
        guard let photo = library.first(where: { $0.id == id }) else { return }
        let started = Date()
        guard let large = try? await renderThumbnail(for: photo, recipe: photo.recipe, longEdge: Self.largeDevelopEdge, timed: true),
              let cg = large.cgImage else { return }
        guard unchanged(photo) else {                    // a look pasted meanwhile: once more, with that
            if library.contains(where: { $0.id == id }) { enqueue(id) }
            return
        }
        let thumbFile = thumbnailURL(for: id)
        let thumb = await Task.detached(priority: .userInitiated) {         // the viewfinder is running
            let small = LibraryThumbnail.downscale(cg)
            return (try? LibraryThumbnail.saveJPEG(small, to: thumbFile)) ?? small
        }.value
        guard let i = library.firstIndex(where: { $0.id == id }) else { return }
        library[i].thumbnail = thumb
        saveLibraryManifest()
        // After the thumbnail, so the large develop is the newer file (`largeDevelop`'s freshness test).
        _ = await keepLarge(large, for: id)
        if !developQueue.contains(id) { note(undeveloped: [id], false) }        // else changed again meanwhile
        // The editor's frame too, so opening this shot skips its RAW decode.
        if let photo = library.first(where: { $0.id == id }), let data = try? await originalData(for: photo) {
            let hint = photo.typeIdentifier.flatMap(UTType.init), cache = previewFrameURL(for: id)
            _ = try? await Task.detached(priority: .utility) { try Self.previewFrame(data: data, typeHint: hint, cache: cache) }.value
        }
        NSLog("SpektraLab develop: %@ done in %.1f s", id.uuidString, Date().timeIntervalSince(started))
    }

    /// Develop and export these photos to Photos one by one, each with its own look, without showing
    /// the editor. Returns how many made it.
    /// `replacingOld`: a photo's print already in Photos goes to Recently Deleted once its new one is saved — all of them
    /// at the end, so iOS asks once, not at every photo.
    func exportPhotos(_ ids: [UUID], replacingOld: Bool = false) async -> Int {
        guard editingPhotoID == nil else { return 0 }
        // A develop (auto-develop) holding the engine: wait for it rather than doing nothing.
        while batchExporting { try? await Task.sleep(nanoseconds: 200_000_000) }
        guard editingPhotoID == nil else { return 0 }
        batchExporting = true
        defer { batchExporting = false; libraryBusy = nil }
        var done = 0
        var old: [String] = []
        var why = ""            // the last one's that failed
        func failed() { if case .failed(let reason) = state { why = "\n" + reason } }
        for (i, id) in ids.enumerated() {
            libraryBusy = nil   // `openLibraryPhoto` refuses while the wall is busy
            await openLibraryPhoto(id)
            guard editingPhotoID == id else { failed(); continue }
            libraryBusy = String(localized: "正在导出 \(i + 1)/\(ids.count)")
            let before = library.first(where: { $0.id == id })?.exportedAt
            let print = replacingOld ? previousPrint()?.assetID : nil
            await export(toPhotos: true)
            // A new export date, not an old one: a photo exported before counted as done even when this one failed.
            let after = library.first(where: { $0.id == id })?.exportedAt
            if let after, after != before { done += 1; old += [print].compactMap { $0 } } else { failed() }
            closeEditor()
        }
        if !old.isEmpty {
            libraryBusy = String(localized: "删除旧成片")
            if await !PhotoLibrary.removePrints(old) { why = String(localized: "（旧的成片没有删除）") + why }
        }
        libraryMessage = (done == ids.count ? String(localized: "已导出 \(done) 张到相册") : String(localized: "已导出 \(done) 张，\(ids.count - done) 张失败")) + why
        return done
    }

    // MARK: - the camera


    /// A frame from the camera, onto the wall with its roll's film and that film's paper.
    /// Returns the wall thumbnail, nil when it could not be kept.
    /// `own`: what else is this photo's (一卷's frame and number), set before it is first saved and developed.
    func addCapturedShot(_ data: Data, isRAW: Bool, look: PhotoRecipe, toPhotos: Bool = false,
                         develop: Bool = false, zoom: Double = 1, askedLongEdge: Int = 0, frame: Int? = nil, file: URL? = nil, own: (inout LibraryPhoto) -> Void = { _ in }) async -> UIImage? {
        let type: UTType = isRAW ? (UTType("com.adobe.raw-image") ?? .rawImage) : .heic
        do {
            let id = try await addPhoto(data: data, name: "", typeHint: type, frame: frame, file: file)
            guard let index = library.firstIndex(where: { $0.id == id }) else { return nil }
            // Numbered once it is on the wall, with no await in between: shots in quick succession took the same number.
            library[index].name = String(format: String(localized: "胶卷 %03d"), highestNumber(after: ["胶卷 ", "Roll "]) + 1)
            library[index].recipe = look
            library[index].captured = true
            // A RAW keeps the whole sensor whatever the digital zoom: the zoom becomes the photo's crop.
            let long = max(library[index].pixelWidth, library[index].pixelHeight)
            NSLog("SpektraLab capture: %@ %dx%d at %.2fx (asked %d)", isRAW ? "RAW" : "HEIF", library[index].pixelWidth,
                  library[index].pixelHeight, zoom, askedLongEdge)
            if isRAW, zoom > 1.01, askedLongEdge > 0, Double(long) >= 0.9 * Double(askedLongEdge) {
                library[index].crop = FrameCrop(width: 1 / zoom, height: 1 / zoom)
                NSLog("SpektraLab capture: RAW at %.2fx kept whole (%d px), cropped in the library", zoom, long)
            }
            own(&library[index])
            saveLibraryManifest()
            let thumbnail = library[index].thumbnail     // before the await below: a shot landing meanwhile moves indices
            if develop { queueDevelop(id) }
            if toPhotos {
                // A copy for Photos: `saveImage` removes the file it is given.
                let copy = FileManager.default.temporaryDirectory
                    .appendingPathComponent("SpektraCam_capture_\(id.uuidString).\(isRAW ? "dng" : "heic")")
                do {
                    try data.write(to: copy)
                    try await PhotoLibrary.saveImage(at: copy)
                } catch {
                    libraryMessage = String(localized: "照片已拍好，但没能存入“照片”：\(error.localizedDescription)")
                }
            }
            return thumbnail
        } catch {
            libraryMessage = String(localized: "照片没能保存：\(error.localizedDescription)")
            return nil
        }
    }

    /// The highest number named after one of these prefixes on the wall or in 最近删除, in either language: a count
    /// of them repeated a name after a delete.
    func highestNumber(after prefixes: [String]) -> Int {
        (library + trash.map(\.photo)).compactMap { p -> Int? in
            prefixes.lazy.compactMap { p.name.hasPrefix($0) ? Int(p.name.dropFirst($0.count)) : nil }.first
        }.max() ?? 0
    }

    // MARK: - the viewfinder's film look


    static let viewfinderLUTSize = 25

    /// A colour cube (`CIColorCubeWithColorSpace`, sRGB in and out, RGBA float, red fastest) of the
    /// roll's film on its own paper: a chart of every colour on a 25³ grid developed once through
    /// the engine. Colour and tone only — the chart is developed with every spatial effect off
    /// (grain, halation, glare, lens, leaks, edge), on a 300 mm "film" so the couplers' 20–200 µm
    /// diffusion stays inside one sample's 8 × 8 block.
    /// `log`: for frames in Apple Log or Log 2 (拍完再冲): their codes in, not sRGB's.
    func viewfinderLUT(roll: String, paper: String? = nil, log: VideoSettings.Space? = nil) async -> Data? {
        guard var look = rollRecipe(roll, paper: paper) else { return nil }
        let key = exportLookKey(recipe: look, crop: nil) + (log.map { "|" + $0.rawValue } ?? "")     // sorted: a plain encode orders `params` anew every time
        if let cached = viewfinderLUTs[key] { return cached }
        // A shot being developed holds the engine, and so does a photo being opened: the chart waits its turn (another roll
        // picked meanwhile ends the wait).
        while batchExporting || exporting || editor.openingPhotoID != nil {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return nil }
        }
        let film = look.filmStock
        // The engine holds one session: developing the chart would take the editor's photo away.
        guard let engine, editingPhotoID == nil else { return nil }
        // A photo opened meanwhile waits for it: developed after that photo's `open`, the chart stood in the editor in its place.
        editor.thumbnailRenders += 1
        defer { editor.thumbnailRenders -= 1 }
        let n = Self.viewfinderLUTSize, tiles = 5, block = 8
        let side = tiles * n * block
        var chart = [Float](repeating: 0, count: side * side * 3)
        let fromLog = AppleLog.toProPhoto(wide: log == .log2)
        for b in 0..<n {
            let tx = (b % tiles) * n, ty = (b / tiles) * n
            for g in 0..<n {
                for r in 0..<n {
                    // The video frame's colour as the scene the RAW sees (ViewfinderCalibration).
                    let code = SIMD3(Float(r), Float(g), Float(b)) / Float(n - 1)
                    let scene = ViewfinderCalibration.scene((code.x, code.y, code.z))
                    var rgb = [scene.0, scene.1, scene.2]
                    if log != nil {
                        let light = simd_max(fromLog * SIMD3(AppleLog.linear(code.x), AppleLog.linear(code.y), AppleLog.linear(code.z)), .zero)
                        rgb = [light.x, light.y, light.z]
                    }
                    for dy in 0..<block {
                        let row = ((ty + g) * block + dy) * side
                        for dx in 0..<block {
                            let i = (row + (tx + r) * block + dx) * 3
                            chart[i] = rgb[0]; chart[i + 1] = rgb[1]; chart[i + 2] = rgb[2]
                        }
                    }
                }
            }
        }
        // 后期 is applied to the developed chart below; its vignette is spatial and would smear the chart.
        var finish = look.adjustments ?? Adjustments()
        finish.vignette = Vignette()
        look.adjustments = nil
        var delta = look.engineDelta(filmName: filmName(for: look.filmStock), imageAspect: 1,
                                     stamp: PhotoStamp())
        let off: [String: ParamValue] = [
            "input_color_space": .string("ProPhoto RGB"), "input_cctf_decoding": .bool(false),
            "output_color_space": .string("sRGB"), "output_cctf_encoding": .bool(true),
            "auto_exposure": .bool(false), "film_format_mm": .number(300),
            "grain_active": .bool(false), "halation_active": .bool(false), "glare_active": .bool(false),
            "lens_blur_um": .number(0), "scene_latitude_active": .bool(false), "leak_kind": .string("off"), "leak_edge": .number(0),
            "diffusion_filter_active": .bool(false), "lens_aberrations_active": .bool(false),
            "overscan_active": .bool(false), "date_imprint_active": .bool(false),
        ]
        delta.merge(off) { _, new in new }
        delta[ParamDefaults.productDefaultsKey] = .bool(true)
        let openDelta = delta
        let chartFrame = DecodedFrame(pixels: FloatRGBPixels(chart), width: side, height: side)
        do {
            let bitmap = try await engine.perform { () -> RenderedBitmap in
                try chartFrame.pixels.withUnsafeBufferPointer { buffer in
                    guard let base = buffer.baseAddress else { throw EngineError.failed(status: -1, message: String(localized: "色卡为空")) }
                    _ = try engine.open(pixels: EnginePixels(data: base, width: side, height: side), params: openDelta)
                }
                try engine.solve(target: "both")
                // The chart is developed to sRGB (its delta says so): tagged so, not as the preview's P3.
                return try engine.renderBitmap(tier: "full", reprint: false, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            }
            var chartImage = bitmap.cgImage
            if finish.isActive, let layer2 = Layer2Renderer.shared {
                chartImage = try layer2.image(try layer2.source(chartImage), finish, space: Layer2Renderer.previewSpace)
            }
            guard let cube = Self.cube(from: chartImage, n: n, tiles: tiles, block: block) else { return nil }
            cube.withUnsafeBytes { raw in
                let f = raw.bindMemory(to: Float.self)
                let mid = ((12 * n + 12) * n + 12) * 4, top = ((24 * n + 24) * n + 24) * 4
                NSLog("SpektraLab viewfinder LUT %@: grey 0.5 → %.3f %.3f %.3f, white → %.3f %.3f %.3f",
                      film, f[mid], f[mid + 1], f[mid + 2], f[top], f[top + 1], f[top + 2])
            }
            viewfinderLUTs[key] = cube
            frame = nil         // the chart took the engine's one session; the next photo opened makes its own
            return cube
        } catch {
            NSLog("SpektraLab viewfinder LUT: FAILED %@", error.localizedDescription)
            return nil
        }
    }

    /// Read the developed chart's sample centres into a colour cube.
    nonisolated static func cube(from image: CGImage, n: Int, tiles: Int, block: Int) -> Data? {
        let w = image.width, h = image.height
        guard w == tiles * n * block, h == w, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
              let raw = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = raw.assumingMemoryBound(to: UInt16.self)
        var cube = [Float](repeating: 1, count: n * n * n * 4)
        for b in 0..<n {
            let tx = (b % tiles) * n, ty = (b / tiles) * n
            for g in 0..<n {
                for r in 0..<n {
                    // The block's centre. A bitmap context's memory starts at the image's top row, the
                    // same row order the chart was written in (flipping here read every edge colour
                    // from another block: white came back red; mid-grey, at the centre, hid it).
                    let x = (tx + r) * block + block / 2, y = (ty + g) * block + block / 2
                    let o = (y * w + x) * 4
                    let c = ((b * n + g) * n + r) * 4
                    cube[c] = Float(px[o]) / 65535; cube[c + 1] = Float(px[o + 1]) / 65535; cube[c + 2] = Float(px[o + 2]) / 65535
                }
            }
        }
        return cube.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// A shot with no film: the camera's own file goes into Photos as it is, and SpektraLab only
    /// links it (no copy here) so it can still be developed later.
    func addShotToPhotos(_ data: Data, isRAW: Bool) async -> UIImage? {
        // Photos refused (no access, or the save failed): the shot is kept in 底片 rather than thrown away.
        func keepHere(_ why: String) async -> UIImage? {
            var look = PhotoRecipe.standard
            look.noFilm = true
            let thumb = await addCapturedShot(data, isRAW: isRAW, look: look)
            if thumb != nil { libraryMessage = why + String(localized: "，照片已留在底片里") }
            return thumb
        }
        guard await PhotoAssets.authorize() else { return await keepHere(String(localized: "没有相册权限")) }
        do {
            let uti = isRAW ? "com.adobe.raw-image" : UTType.heic.identifier
            let assetID = try await PhotoAssets.save(data, uti: uti)
            // 无胶卷: Photos only, not 底片 (open it from the 系统相册 view to develop it).
            guard let asset = PhotoAssets.asset(assetID) else { return nil }
            return await PhotoAssets.thumbnail(asset, side: LibraryThumbnail.maxPixel)
        } catch {
            return await keepHere(String(localized: "没能存进相册：\(error.localizedDescription)"))
        }
    }
}
