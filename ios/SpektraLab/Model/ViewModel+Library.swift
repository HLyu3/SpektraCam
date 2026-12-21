//  ViewModel+Library.swift — loading and saving the library, importing. The wall, culling, the develop queue and pairs are
//  `ViewModel+Wall/+Develop/+Pairs.swift`.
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
    // MARK: - the photo wall

    struct ReimportOffer: Identifiable { let id = UUID(); let urls: [URL]; let count: Int }

    var editingPhoto: LibraryPhoto? {
        guard let id = editingPhotoID else { return nil }
        return library.first { $0.id == id }
    }

    /// The stocks, in the order the scrolling strip shows them.
    /// Films and papers by maker, then by name (upstream 2.4.1's `brandOrder`): every picker reads these.
    var films: [Stock] { Stock.ordered(StockCatalog.shown(catalog.films + catalog.slides)) }

    var papers: [Stock] { Stock.ordered(StockCatalog.shown(catalog.papers)) }

    /// The editor's name for the look: "无胶片" or the film.
    var currentLookName: String { recipe.noFilm == true ? String(localized: "无胶片") : currentFilmName }

    var currentFilmName: String {
        films.first { $0.id == filmStock }?.name ?? filmStock
    }

    var currentPaperName: String {
        papers.first { $0.id == printStock }?.name ?? printStock
    }

    /// Where a 局部 layer acts on the open picture, as a red overlay, worked out off the main thread (its found and
    /// painted masks cached with the blend's).
    func localMaskImage(_ layer: LocalAdjustment) async -> CGImage? {
        guard let source = layer2Source, let blend = LocalBlend.shared else { return nil }
        return await Task.detached(priority: .userInitiated) { blend.overlay(source, layer) }.value
    }

    /// The photo in the editor is a half-frame pair (its 片幅 row offers 半格双拼).
    var editingIsPair: Bool { editingPhotoID.flatMap { id in library.first { $0.id == id } }?.pair != nil }

    var selectedGate: FilmGate {
        FilmGateCatalog.resolve(selection: overscanFormat, imageAspect: naturalAspect)
    }

    /// The crop shape handed to the engine. The engine reads the strip's
    /// direction from this shape, so changing it here changes the real
    /// perforations and rebate, not just the SwiftUI frame.
    var filmCropAspect: CGFloat {
        stripOrientation.targetAspect(for: selectedGate, sourceAspect: naturalAspect)
    }

    var gateDisplayName: String {
        overscanFormat == FilmGateCatalog.automaticID
            ? String(localized: "自动 · \(selectedGate.title)")
            : selectedGate.title
    }

    var filmEdgeDisplayName: String {
        guard filmBorderEnabled else { return String(localized: "关闭") }
        return stripOrientation == .automatic
            ? gateDisplayName
            : "\(gateDisplayName) · \(stripOrientation.title)"
    }

    var stripOrientationAvailable: Bool { !selectedGate.isSquare }

    var dateBackAvailable: Bool { selectedGate.supportsDateBack }

    var dateStampText: String {
        let parts = Calendar(identifier: .gregorian).dateComponents(
            [.year, .month, .day], from: dateStampDate)
        return String(format: "'%02d %02d %02d",
                      (parts.year ?? 2000) % 100,
                      parts.month ?? 1,
                      parts.day ?? 1)
    }

    /// A rebate date needs the film edge around the gate. Without it the
    /// engine prints the date in the picture instead.
    var effectiveDateBackPlacement: DateBackPlacement {
        filmBorderEnabled ? dateBackPlacement : .frame
    }

    /// Enough state to diagnose an engine failure without a debugger.
    var diagnostics: String {
        let root = engine?.resources.path ?? SpektraEngine.defaultResources().path
        return [
            "state: \(state)",
            "profiles: \(catalog.films.count) films / \(catalog.slides.count) slides / \(catalog.papers.count) papers",
            "resources: \(root)",
            "engine: \(engine == nil ? "not started" : "ready")",
            "film edge: \(filmBorderEnabled ? "on" : "off") · \(gateDisplayName) · \(stripOrientation.detail) · crop \(String(format: "%.4f", filmCropAspect))",
            "status: \(statusText)"
        ].joined(separator: "\n")
    }

    // MARK: - importing

    /// Load original bytes, preferring a RAW representation when the picker
    /// exposes one. Plain `Data.self` is re-encoded by Photos for RAW assets.
    static func loadData(from item: PhotosPickerItem) async throws -> Data {
        if let raw = try? await item.loadTransferable(type: PickedImageData.self)?.data,
           !raw.isEmpty {
            return raw
        }
        return try await item.loadTransferable(type: Data.self) ?? Data()
    }

    /// Import several photographs from Photos. Importing only fills the wall;
    /// it does not steal the screen by opening the first one.
    func importPickedItems(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        // A photo picked from Photos is linked, not copied: its original stays the one in Photos.
        // Without library access (or without an identifier) it is copied as before.
        let canLink = await PhotoAssets.authorize()
        libraryBusy = String(localized: "正在导入 0/\(items.count)")
        var imported = 0
        var failed = 0
        for (index, item) in items.enumerated() {
            libraryBusy = String(localized: "正在导入 \(index + 1)/\(items.count)")
            if canLink, let id = item.itemIdentifier, PhotoAssets.asset(id) != nil {
                if await linkAsset(id) != nil { imported += 1 } else { failed += 1 }
                continue
            }
            do {
                let data = try await Self.loadData(from: item)
                guard !data.isEmpty else { throw DecodeError.unreadable(String(localized: "照片没有返回数据")) }
                let hint = item.supportedContentTypes.first { $0.conforms(to: .rawImage) }
                    ?? item.supportedContentTypes.first
                    ?? ImageDecoder.inferredRAWTypeHint(for: data)
                let name = String(format: String(localized: "照片 %02d"), library.count + 1)
                try await addPhoto(data: data, name: name, typeHint: hint)
                imported += 1
            } catch {
                failed += 1
            }
            await Task.yield()
        }
        await developImportThumbnails()
        libraryMessage = failed == 0
            ? String(localized: "已导入 \(imported) 张照片")
            : String(localized: "已导入 \(imported) 张，\(failed) 张无法读取")
    }

    /// Import one or more files, including the RAW containers Photos may only
    /// expose as a rendered preview.
    /// Files and folders from the Files app, a memory card or another app. A folder is read through (a card's
    /// DCIM and its subfolders); of a RAW + JPEG pair only the RAW comes in; a file imported before (same name,
    /// size and date) is skipped, so a card can be imported again and only its new frames arrive.
    func importFiles(from urls: [URL], again: Bool = false) async {
        guard !urls.isEmpty else { return }
        var scoped: [URL] = []
        for url in urls where url.startAccessingSecurityScopedResource() { scoped.append(url) }
        defer { for url in scoped { url.stopAccessingSecurityScopedResource() } }

        let keys: [URLResourceKey] = [.isDirectoryKey, .contentTypeKey, .fileSizeKey, .contentModificationDateKey]
        func picture(_ u: URL) -> Bool { RAWTypes.isPicture(u) }
        var files: [URL] = []
        for url in urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let u = walk?.nextObject() as? URL { if picture(u) { files.append(u) } }
            } else {
                files.append(url)
            }
        }
        // RAW + JPEG from one exposure: the RAW is the negative.
        func isRAW(_ u: URL) -> Bool { RAWTypes.hint(forExtension: u.pathExtension)?.conforms(to: .rawImage) ?? false }
        let rawStems = Set(files.filter(isRAW).map { $0.deletingPathExtension().path.lowercased() })
        files = files.filter { isRAW($0) || !rawStems.contains($0.deletingPathExtension().path.lowercased()) }
        files.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        let present = Set((library + trash.map(\.photo)).compactMap(\.importedFrom))   // a trashed one comes back by 恢复
        func identity(_ u: URL) -> String {
            let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return "\(u.lastPathComponent)|\(v?.fileSize ?? 0)|\(Int(v?.contentModificationDate?.timeIntervalSince1970 ?? 0))"
        }
        let fresh = again ? files : files.filter { !present.contains(identity($0)) }
        let skipped = files.count - fresh.count
        guard !fresh.isEmpty else {
            if files.isEmpty { libraryMessage = String(localized: "没有找到照片或 RAW 文件") } else { reimportOffer = ReimportOffer(urls: urls, count: skipped) }
            return
        }
        libraryBusy = String(localized: "正在导入 0/\(fresh.count)")
        var imported = 0
        var failures: [String] = []
        for (index, url) in fresh.enumerated() {
            libraryBusy = String(localized: "正在导入 \(index + 1)/\(fresh.count)")
            NSLog("SpektraLab import: %d/%d %@", index + 1, fresh.count, url.lastPathComponent)
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url, options: [.mappedIfSafe])
                guard !data.isEmpty else { throw DecodeError.unreadable(String(localized: "文件为空")) }
                let hint = RAWTypes.hint(forExtension: url.pathExtension)
                try await addPhoto(data: data,
                                   name: url.deletingPathExtension().lastPathComponent,
                                   typeHint: hint, importedFrom: identity(url))
                imported += 1
            } catch {
                failures.append("\(url.lastPathComponent)：\(Self.importFailureReason(error, url: url))")
            }
            await Task.yield()
        }
        await developImportThumbnails()
        var parts = [String(localized: "已导入 \(imported) 张")]
        if skipped > 0 { parts.append(String(localized: "\(skipped) 张导入过，已跳过")) }
        if !failures.isEmpty {
            importFailures = ImportFailures(summary: parts.joined(separator: "，"), lines: failures)
        } else {
            libraryMessage = parts.joined(separator: "，")
        }
    }

    struct ImportFailures: Identifiable { let id = UUID(); let summary: String; let lines: [String] }

    /// Why a file did not import, in a few words.
    static func importFailureReason(_ error: Error, url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "x3f": return String(localized: "Sigma Foveon RAW 暂不支持")
        case "gpr": return String(localized: "GoPro GPR RAW 暂不支持")
        default: break
        }
        let text = error.localizedDescription
        if text.contains("Unsupported") { return String(localized: "这种 RAW 格式读不了") }
        if text.contains(String(localized: "文件为空")) { return String(localized: "文件是空的") }
        return String(localized: "无法读取")
    }

    /// The old "imported before" list (name|size|mtime), read once by `adoptLegacyImportList`.
    static let importedSourcesKey = "SpektraLab.importedSources"

    /// Single-file compatibility entry point for the DEBUG probe.
    func importFile(from url: URL) async {
        await importFiles(from: [url])
    }

    /// Put the bytes on disk, make the wall's thumbnail, and append the photo.
    @discardableResult
    func addPhoto(data: Data, name: String, typeHint: UTType?, importedFrom: String? = nil) async throws -> UUID {
        let root = libraryRoot
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let id = UUID()
        let ext = typeHint?.preferredFilenameExtension ?? "img"
        let fileName = "\(id.uuidString).\(ext)"
        let originalURL = root.appendingPathComponent(fileName)
        try data.write(to: originalURL, options: .atomic)

        let made = LibraryThumbnail.from(data: data)
        NSLog("SpektraLab import: ImageIO thumbnail %@", made == nil ? "none" : "ok")
        let thumbnail = made?.0 ?? LibraryThumbnail.placeholder()
        var width = made?.1 ?? thumbnail.cgImage?.width ?? 0
        var height = made?.2 ?? thumbnail.cgImage?.height ?? 0
        var aspect = Double(thumbnail.size.width / max(thumbnail.size.height, 1))
        // A RAW ImageIO cannot read (LibRaw's formats): its shape from LibRaw, its thumbnail developed afterwards.
        // ImageIO's thumbnail of a RAW can be the file's own tiny preview (Mamiya MEF 192×144) or a black one
        // (Kodak DCR): those are developed after the import too.
        // A picture ImageIO cannot read at all (a damaged JPEG, a file that only looks like one): nothing else reads it
        // either, so it is refused rather than kept as a grey tile that never opens. RAWs are tried by LibRaw below.
        if made == nil, typeHint?.conforms(to: .rawImage) != true {
            try? FileManager.default.removeItem(at: originalURL)
            throw DecodeError.unreadable(String(localized: "无法读取"))
        }
        let poorThumbnail = made.map { t in
            max(t.0.size.width, t.0.size.height) < 600 || t.0.cgImage.map { ImageDecoder.isBlack(CIImage(cgImage: $0)) } == true
        } ?? true
        let needsDevelopedThumbnail = poorThumbnail && typeHint?.conforms(to: .rawImage) == true
        if needsDevelopedThumbnail {
            // Nothing here reads it either: refuse it rather than keep a photo that never opens.
            let frame: DecodedFrame
            do {
                frame = try await Task.detached(priority: .userInitiated, operation: {
                    try ImageDecoder.decode(data: data, maxLongEdge: 1200, typeHint: typeHint)
                }).value
            } catch {
                try? FileManager.default.removeItem(at: originalURL)
                NSLog("SpektraLab import: refused %@ — %@", name, error.localizedDescription)
                throw error
            }
            width = frame.width; height = frame.height
            aspect = Double(frame.width) / Double(max(frame.height, 1))
        }
        try LibraryThumbnail.saveJPEG(thumbnail, to: thumbnailURL(for: id))

        let photo = LibraryPhoto(id: id,
                                 name: name,
                                 fileName: fileName,
                                 typeIdentifier: typeHint?.identifier,
                                 pixelWidth: width,
                                 pixelHeight: height,
                                 sourceAspect: aspect,
                                 createdAt: Date(),
                                 recipe: newPhotoRecipe,
                                 frameNumber: CameraBody.takeFrame(),
                                 importedFrom: importedFrom,
                                 isEdited: false,
                                 thumbnail: thumbnail)
        library.insert(photo, at: 0)
        saveLibraryManifest()
        if needsDevelopedThumbnail { thumbnailsToDevelop.append(id) }
        return id
    }

    /// Decode and open one photograph in the editor's engine session. This is
    /// the old import path minus the library write: the photo already exists
    /// on the wall.
    /// `<id>-preview.f16`: the photo's decoded preview frame (`FrameCache`).
    func previewFrameURL(for id: UUID) -> URL { libraryRootURL.appendingPathComponent("\(id.uuidString)-preview.f16") }

    /// The photo's uncropped decode at the preview size: from the cache, else decoded (and kept). Off the main thread.
    nonisolated static func previewFrame(data: Data, typeHint: UTType?, cache: URL?) throws -> DecodedFrame {
        let edge = ImageDecoder.previewLongEdge
        if let cache, let kept = FrameCache.read(cache, edge: edge) { return kept }
        let decoded = try ImageDecoder.decode(data: data, maxLongEdge: edge, typeHint: typeHint)
        if let cache { FrameCache.write(decoded, edge: edge, to: cache) }
        return decoded
    }

    /// The viewer warms the photo it shows: its preview-size decode cached, so 编辑 skips the first decode
    /// (0.4–1 s measured on a 17 Pro Max, against ~30 ms from the cache). Decode only: the engine is not touched.
    func warmPreviewFrame(_ id: UUID) async {
        guard let photo = library.first(where: { $0.id == id }) else { return }
        let cache = previewFrameURL(for: id)
        guard !FileManager.default.fileExists(atPath: cache.path),
              let data = try? await originalData(for: photo) else { return }
        let hint = photo.typeIdentifier.flatMap(UTType.init)
        let t0 = CACurrentMediaTime()
        _ = try? await Task.detached(priority: .utility) { try Self.previewFrame(data: data, typeHint: hint, cache: cache) }.value
        NSLog("SpektraLab timing: warmed %@ in %.0f ms", photo.name, (CACurrentMediaTime() - t0) * 1000)
    }

    func loadPhoto(data: Data, typeHint: UTType?, name: String, cacheID: UUID? = nil) async throws {
        sourceGeneration &+= 1
        effectReloadNeeded = false
        originalData = data
        originalTexture = nil
        originalTypeHint = typeHint
        // Off the main thread: decoding a 48 MP original here froze the page (the viewer's 编辑 spinner came late).
        let crop = self.crop, gains = recipe.sceneBalance, repairs = recipe.repairs
        let t0 = CACurrentMediaTime()
        let cache = cacheID.map(previewFrameURL)
        let decoded = try await Task.detached(priority: .userInitiated) {
            try Self.previewFrame(data: data, typeHint: typeHint, cache: cache).healed(repairs).applying(crop).balanced(gains)
        }.value
        NSLog("SpektraLab timing: decode %dx%d in %.0f ms", decoded.width, decoded.height, (CACurrentMediaTime() - t0) * 1000)
        naturalAspect = CGFloat(decoded.width) / CGFloat(max(decoded.height, 1))
        recipe = normalized(recipe)
        let framed = (filmBorderEnabled
            ? decoded.centerCropped(toTargetAspect: filmCropAspect)
            : decoded).burned(Watermark.film(watermarkShelf.resolved(recipe.watermarks))).exposedLocally(recipe.filmLocals)
        try await loadFrame(framed)
        statusText = String(localized: "已载入 \(name) · \(decoded.width)×\(decoded.height) · \(String(format: "%.1f", decoded.megapixels)) MP")
    }

    /// The look currently on the canvas, ready to be stored on a photo or
    /// copied to the wall's recipe clipboard.
    var currentRecipe: PhotoRecipe { recipe }

    /// Every path that opens a session uses the same complete delta. The
    /// stocks are not enough: the film edge and date back are exposure on the
    /// negative, so leaving them out here would make the preview and export
    /// disagree with the controls.
    func currentEngineDelta() -> [String: ParamValue] {
        var delta = currentRecipe.engineDelta(filmName: currentFilmName,
                                  frameNumber: editingPhoto?.frameNumber ?? 12,
                                  imageAspect: naturalAspect,
                                  stamp: dateStampDate,
                                  shootingData: shootingDataText,
                                  cameraEV: editingPhoto?.cameraEV)
        // The live tier at the preview size the photo was decoded at (Settings › 预览尺寸).
        delta["preview_long_edge"] = .number(Double(ImageDecoder.previewLongEdge))
        // A slide with HDR on develops stretched, with one grain seed for both renditions (`HDRSlide`).
        for (k, v) in HDRSlide.sdrWire(on: isSlideHDR, seed: editingPhotoID?.hashValue ?? 1) { delta[k] = v }
        return delta
    }

    /// The delta for `spk_open` only. `product_defaults` selects the product's
    /// defaults at open time; `spk_set_params` does not accept the key, so it
    /// must not be part of `currentEngineDelta()`, which also feeds the live
    /// parameter updates.
    func currentOpenDelta() -> [String: ParamValue] {
        var delta = currentEngineDelta()
        delta[ParamDefaults.productDefaultsKey] = .bool(true)
        return delta
    }

}
