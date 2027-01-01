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
        guard let id = editor.openingPhotoID ?? editingPhotoID else { return nil }
        return library.first { $0.id == id }
    }

    /// The stocks, in the order the scrolling strip shows them.
    /// Films and papers by maker, then by name (upstream 2.4.1's `brandOrder`): every picker reads these.
    var films: [Stock] { Stock.ordered(StockCatalog.shown(catalog.films + catalog.slides)) }

    var papers: [Stock] { Stock.ordered(StockCatalog.shown(catalog.papers)) }

    /// The editor's name for the look: "无胶片" or the film.
    var currentLookName: String { recipe.noFilm == true ? String(localized: "无胶片") : currentFilmName }

    var currentFilmName: String { filmName(for: filmStock) }

    var currentPaperName: String { paperName(of: recipe) }

    /// The look is on its paper: not a slide or a negative scanned, nor a digital intermediate.
    func isPrinted(_ look: PhotoRecipe) -> Bool {
        !catalog.isSlide(look.filmStock) && !look.isOn(.scanFilm) && !look.isOn(.digitalIntermediate)
    }

    /// What a look is printed on, in words.
    func paperName(of look: PhotoRecipe) -> String {
        if catalog.isSlide(look.filmStock) { return String(localized: "扫描（反转片）") }
        if look.isOn(.scanFilm) { return String(localized: "扫描底片") }
        if look.isOn(.digitalIntermediate) { return String(localized: "数字中间片") }
        return filmName(for: look.printStock)
    }

    /// Where a 局部 layer acts on the open picture, as a red overlay, worked out off the main thread (its found and
    /// painted masks cached with the blend's).
    func localMaskImage(_ layer: LocalAdjustment) async -> CGImage? {
        guard let source = layer2Source, let blend = LocalBlend.shared else { return nil }
        return await Task.detached(priority: .userInitiated) { blend.overlay(source, layer) }.value
    }

    /// The photo in the editor is a half-frame pair (its 片幅 row offers 半格双拼).
    var editingIsPair: Bool { editingPhoto?.pair != nil }

    var selectedGate: FilmGate {
        FilmGateCatalog.resolve(selection: overscanFormat, imageAspect: naturalAspect, pair: editingIsPair)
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

    var stripOrientationAvailable: Bool { !selectedGate.isSquare }

    /// A 35 mm back prints on the bare picture whatever its shape; on the film, only where the gate's cameras had one.
    var dateBackAvailable: Bool { !filmBorderEnabled || selectedGate.supportsDateBack }

    /// The date and data line on the film: written by hand, else the photograph's own.
    var dateStampDate: Date { recipe.dateStamp ?? editor.stamp.day }
    var shootingDataText: String { recipe.shootingData ?? editor.stamp.data }

    var dateStampText: String { PhotoStamp.text(dateStampDate, dateBackOrder) }

    /// What the date back prints of a photo itself: the day it was taken, a pair's second picture its own, and its
    /// exposure from the file's header.
    func stamp(of photo: LibraryPhoto, data: Data) async -> PhotoStamp {
        let second = photo.pair.flatMap { pair in (library + trash.map(\.photo)).first { $0.id == pair.right } }
        let type = photo.typeIdentifier.flatMap(UTType.init)
        return PhotoStamp(day: photo.takenAt, secondDay: second?.takenAt,
                          data: await Task.detached(priority: .userInitiated) { Self.captureInfo(data, type: type).line }.value)
    }

    /// A failure as the page says it. The engine's and the decoders' own words, English, go to the log and 诊断信息.
    func words(_ error: Error) -> String {
        let own = error.localizedDescription
        switch error {
        case is EngineError, is DecodeError, is Layer2Renderer.Failure: break
        default: return own         // the system's, or already in the user's language
        }
        lastError = own
        NSLog("SpektraLab error: %@", own)
        if own.localizedCaseInsensitiveContains("memory") { return String(localized: "内存不够，关掉别的 App 再试一次") }
        switch error {
        case DecodeError.emptyImage: return String(localized: "文件是空的")
        case DecodeError.tooLarge: return String(localized: "照片太大，这台设备读不了")
        case is DecodeError: return String(localized: "这张照片读不出来")
        case EngineError.noDevice: return String(localized: "这台设备没有可用的 Metal 设备")
        case EngineError.noResources: return String(localized: "引擎文件不完整，重新安装 App 试试")
        case EngineError.failed(let status, _): return String(localized: "引擎出错了（\(Int(status))），详情在诊断信息里")
        default: return String(localized: "后期处理出错了，详情在诊断信息里")
        }
    }

    /// Enough state to diagnose an engine failure without a debugger.
    var diagnostics: String {
        let root = engine?.resources.path ?? SpektraEngine.defaultResources().path
        var system = utsname()
        uname(&system)
        let phone = withUnsafeBytes(of: system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return [
            "app: \(UpdateCheck.current) (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")) · iOS \(UIDevice.current.systemVersion) · \(phone)",
            "last crash: \(CrashLog.last ?? "none")",
            "state: \(state)",
            "profiles: \(catalog.films.count) films / \(catalog.slides.count) slides / \(catalog.papers.count) papers",
            "resources: \(root)",
            "engine: \(engine == nil ? "not started" : "ready")",
            "film edge: \(filmBorderEnabled ? "on" : "off") · \(gateDisplayName) · \(stripOrientation.detail) · crop \(String(format: "%.4f", filmCropAspect))",
            "status: \(statusText)",
            "last error: \(lastError ?? "none")"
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
        var imported = 0, skipped = 0
        var failures: [String] = []
        for (index, item) in items.enumerated() {
            libraryBusy = String(localized: "正在导入 \(index + 1)/\(items.count)")
            if canLink, let id = item.itemIdentifier, PhotoAssets.asset(id) != nil {
                if library.contains(where: { $0.assetID == id }) { skipped += 1; continue }
                if await linkAsset(id) != nil { imported += 1; continue }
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
                let name = String(format: String(localized: "照片 %02d"), index + 1)
                failures.append(String(localized: "\(name)：\(Self.importFailureReason(error))"))
            }
            await Task.yield()
        }
        await finishImport(imported, skipped: skipped, failures: failures)
    }

    /// The new photos' pictures, then how it went.
    private func finishImport(_ imported: Int, skipped: Int = 0, failures: [String]) async {
        await developImportThumbnails()
        var parts = [String(localized: "已导入 \(imported) 张")]
        if skipped > 0 { parts.append(String(localized: "\(skipped) 张导入过，已跳过")) }
        let summary = parts.joined(separator: String(localized: "，"))
        if failures.isEmpty { libraryMessage = summary } else { importFailures = ImportFailures(summary: summary, lines: failures) }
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
                // Off the main thread: a file on a card is read here, not mapped.
                let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url, options: [.mappedIfSafe]) }.value
                guard !data.isEmpty else { throw DecodeError.unreadable(String(localized: "文件为空")) }
                let hint = RAWTypes.hint(forExtension: url.pathExtension)
                try await addPhoto(data: data,
                                   name: url.deletingPathExtension().lastPathComponent,
                                   typeHint: hint, importedFrom: identity(url))
                imported += 1
            } catch {
                failures.append(String(localized: "\(url.lastPathComponent)：\(Self.importFailureReason(error, url: url))"))
            }
            await Task.yield()
        }
        await finishImport(imported, skipped: skipped, failures: failures)
    }

    struct ImportFailures: Identifiable { let id = UUID(); let summary: String; let lines: [String] }

    /// Why a file did not import, in a few words.
    static func importFailureReason(_ error: Error, url: URL? = nil) -> String {
        switch url?.pathExtension.lowercased() {
        case "x3f": return String(localized: "Sigma Foveon RAW 暂不支持")
        case "gpr": return String(localized: "GoPro GPR RAW 暂不支持")
        default: break
        }
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace { return String(localized: "手机空间不够") }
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
    func addPhoto(data: Data, name: String, typeHint: UTType?, importedFrom: String? = nil, frame: Int? = nil, file: URL? = nil) async throws -> UUID {
        try FileManager.default.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
        let id = UUID()
        let fileName = "\(id.uuidString).\(typeHint?.preferredFilenameExtension ?? "img")"
        let original = libraryRoot.appendingPathComponent(fileName)
        let taken = try await Intake.shared.take(data, from: file, typeHint: typeHint, original: original, thumbnail: thumbnailURL(for: id))

        let photo = LibraryPhoto(id: id,
                                 name: name,
                                 fileName: fileName,
                                 typeIdentifier: typeHint?.identifier,
                                 pixelWidth: taken.width,
                                 pixelHeight: taken.height,
                                 sourceAspect: taken.aspect,
                                 createdAt: Date(),
                                 recipe: newPhotoRecipe,
                                 rating: taken.stars,
                                 frameNumber: frame ?? CameraBody.takeFrame(),
                                 capturedAt: taken.capturedAt,
                                 importedFrom: importedFrom,
                                 isEdited: false,
                                 thumbnail: taken.thumbnail)
        library.insert(photo, at: 0)
        saveLibraryManifest()
        // 设置 › 新照片 may give it a film: the file's own thumbnail is not that.
        if photo.recipe.noFilm != true { queueDevelop(id) } else if taken.isPoor { thumbnailsToDevelop.append(id) }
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
        guard !FrameCache.has(cache, edge: ImageDecoder.previewLongEdge),
              let data = try? await originalData(for: photo) else { return }
        let hint = photo.typeIdentifier.flatMap(UTType.init)
        let t0 = CACurrentMediaTime()
        _ = try? await Task.detached(priority: .utility) { try Self.previewFrame(data: data, typeHint: hint, cache: cache) }.value
        NSLog("SpektraLab timing: warmed %@ in %.0f ms", photo.name, (CACurrentMediaTime() - t0) * 1000)
    }

    func loadPhoto(data: Data, typeHint: UTType?, name: String, cacheID: UUID? = nil) async throws {
        sourceGeneration &+= 1
        effectReloadNeeded = false
        dropDetail()
        originalData = data
        originalTexture = nil
        showingOriginal = false
        originalTypeHint = typeHint
        // Off the main thread: decoding a 48 MP original here froze the page (the viewer's 编辑 spinner came late).
        let crop = self.crop, gains = recipe.sceneBalance, repairs = recipe.repairs
        let t0 = CACurrentMediaTime()
        let cache = cacheID.map(previewFrameURL)
        let (decoded, photograph) = try await Task.detached(priority: .userInitiated) {
            let whole = try Self.previewFrame(data: data, typeHint: typeHint, cache: cache)
            return (whole.healed(repairs).applying(crop).balanced(gains), ExportWriter.photographSize(of: data, decoded: whole))
        }.value
        editor.photograph = photograph
        NSLog("SpektraLab timing: decode %dx%d in %.0f ms", decoded.width, decoded.height, (CACurrentMediaTime() - t0) * 1000)
        try await loadFrame(framed(decoded))
        statusText = String(localized: "已载入 \(name) · \(decoded.width)×\(decoded.height) · \(String(format: "%.1f", decoded.megapixels)) MP")
    }

    /// The preview's decode as the film takes it: cut to the gate, the film's own marks and local exposure on it.
    func framed(_ decoded: DecodedFrame) async -> DecodedFrame {
        naturalAspect = CGFloat(decoded.width) / CGFloat(max(decoded.height, 1))
        recipe = normalized(recipe)
        let gate = filmBorderEnabled ? filmCropAspect : nil, locals = recipe.filmLocals
        let marks = Watermark.film(watermarkShelf.resolved(recipe.watermarks))
        return await Task.detached(priority: .userInitiated) {
            (gate.map { decoded.centerCropped(toTargetAspect: $0) } ?? decoded).burned(marks).exposedLocally(locals)
        }.value
    }

    /// The look currently on the canvas, ready to be stored on a photo or
    /// copied to the wall's recipe clipboard.
    var currentRecipe: PhotoRecipe { recipe }

    /// Every path that opens a session uses the same complete delta. The
    /// stocks are not enough: the film edge and date back are exposure on the
    /// negative, so leaving them out here would make the preview and export
    /// disagree with the controls.
    func currentEngineDelta() -> [String: ParamValue] {
        var look = currentRecipe
        look.filmBorderEnabled = filmBorderEnabled
        var delta = look.engineDelta(filmName: currentFilmName,
                                  frameNumber: editingPhoto?.frameNumber ?? 12,
                                  imageAspect: naturalAspect,
                                  pair: editingIsPair,
                                  stamp: editor.stamp,
                                  cameraEV: editingPhoto?.cameraEV)
        // The live tier at the preview size the photo was decoded at (Settings › 预览尺寸).
        delta["preview_long_edge"] = .number(Double(ImageDecoder.previewLongEdge))
        // A slide with HDR on develops stretched, with one grain seed for both renditions (`HDRSlide`).
        for (k, v) in HDRSlide.sdrWire(on: isSlideHDR, seed: editingPhoto?.id.hashValue ?? 1) { delta[k] = v }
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

/// A new photo's file work: its original written, its thumbnail made, its size and date read. Off the main thread (each 0.3–0.9 s
/// for a 48 MP file: the page stood still through an import, the viewfinder after a shot) and one photo after another, so
/// shots in quick succession keep their order.
private actor Intake {
    static let shared = Intake()

    struct Taken {
        var width: Int, height: Int
        var aspect: Double
        var thumbnail: UIImage
        /// The thumbnail is none, or no picture of the photograph (`LibraryThumbnail.isPoor`): it is developed afterwards.
        var isPoor: Bool
        var capturedAt: Date?
        /// Given in the camera.
        var stars: Int
    }

    /// `from`: the file the data was read from, where it stays as well (a roll's negative): cloned, it takes no room twice.
    func take(_ data: Data, from file: URL?, typeHint: UTType?, original: URL, thumbnail url: URL) throws -> Taken {
        if let file { try FileManager.default.copyItem(at: file, to: original) } else { try data.write(to: original, options: .atomic) }
        do { return try read(data, typeHint: typeHint, original: original, thumbnail: url) } catch {
            try? FileManager.default.removeItem(at: original)       // refused: not left behind
            NSLog("SpektraLab import: refused %@ — %@", original.lastPathComponent, error.localizedDescription)
            throw error
        }
    }

    private func read(_ data: Data, typeHint: UTType?, original: URL, thumbnail url: URL) throws -> Taken {
        let isRAW = typeHint?.conforms(to: .rawImage) == true
        var made = LibraryThumbnail.from(data: data)
        if isRAW, LibraryThumbnail.isPoor(made), let own = ImageDecoder.ownPreview(of: data, type: typeHint, maxPixel: LibraryThumbnail.maxPixel) {
            made = UIImage(cgImage: own)
        }
        NSLog("SpektraLab import: ImageIO thumbnail %@", made == nil ? "none" : "ok")
        // A picture ImageIO cannot read at all (a damaged JPEG, a file that only looks like one): nothing else reads it
        // either, so it is refused rather than kept as a grey tile that never opens. RAWs are tried by LibRaw below.
        if made == nil, !isRAW { throw DecodeError.unreadable(String(localized: "无法读取")) }
        let thumbnail = made ?? LibraryThumbnail.placeholder
        var size = ExportWriter.pixelSize(of: data)
        var aspect = Double(thumbnail.size.width / max(thumbnail.size.height, 1))
        // A RAW ImageIO cannot read (LibRaw's formats), or makes a poor picture of: its shape from the decoder. When that
        // does not read it either, it is refused.
        let isPoor = isRAW && LibraryThumbnail.isPoor(made)
        if isPoor {
            let frame = try ImageDecoder.decode(data: data, maxLongEdge: 1200, typeHint: typeHint)
            size = size ?? (frame.width, frame.height)
            aspect = Double(frame.width) / Double(max(frame.height, 1))
        }
        return Taken(width: size?.width ?? Int(thumbnail.size.width), height: size?.height ?? Int(thumbnail.size.height),
                     aspect: aspect, thumbnail: try LibraryThumbnail.saveJPEG(thumbnail, to: url), isPoor: isPoor,
                     capturedAt: ViewModel.exifDate(original), stars: CameraStars.read(data))
    }
}
