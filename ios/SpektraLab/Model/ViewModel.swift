//  ViewModel.swift — the app's state, and the loop that drives the engine.
//
//  One `ObservableObject` holds the whole app: the frame, the stocks, the
//  parameters, the rendered texture, and the errors. SwiftUI reads it; the
//  engine is driven from it.
//
//  **The render loop is the interesting part.** A slider drag must not queue
//  a hundred renders: the engine would work through them all after the finger
//  is already up, and the user would watch the preview lag behind their own
//  hand. So a change marks the render *stale*, and a render runs only when
//  the user stops moving — with one render in flight at a time, and a newer
//  request replacing an older one rather than queueing behind it.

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

@MainActor
@Observable
final class ViewModel {
    // MARK: - the stores (state by domain; `Model/Stores/`)

    let editor = EditorSessionStore()
    let libraryStore = LibraryStore()
    let capture = CaptureSessionStore()

    // EditorSessionStore
    var renderedTexture: MTLTexture? { get { editor.renderedTexture } _modify { yield &editor.renderedTexture } }
    var renderIdentity: String { get { editor.renderIdentity } _modify { yield &editor.renderIdentity } }
    var lastRenderMs: Double { get { editor.lastRenderMs } _modify { yield &editor.lastRenderMs } }
    var sourceSize: CGSize { get { editor.sourceSize } _modify { yield &editor.sourceSize } }
    var recipe: PhotoRecipe { get { editor.recipe } _modify { yield &editor.recipe } }
    var crop: FrameCrop { get { editor.crop } _modify { yield &editor.crop } }
    var canUndo: Bool { get { editor.canUndo } _modify { yield &editor.canUndo } }
    var canRedo: Bool { get { editor.canRedo } _modify { yield &editor.canRedo } }
    var undoStack: [EditSnapshot] { get { editor.undoStack } _modify { yield &editor.undoStack } }
    var redoStack: [EditSnapshot] { get { editor.redoStack } _modify { yield &editor.redoStack } }
    var settled: EditSnapshot? { get { editor.settled } _modify { yield &editor.settled } }
    var settleTask: Task<Void, Never>? { get { editor.settleTask } _modify { yield &editor.settleTask } }
    var showingOriginal: Bool { get { editor.showingOriginal } _modify { yield &editor.showingOriginal } }
    var originalTexture: MTLTexture? { get { editor.originalTexture } _modify { yield &editor.originalTexture } }
    var printTexture: MTLTexture? { get { editor.printTexture } _modify { yield &editor.printTexture } }
    var layer2Source: Layer2Source? { get { editor.layer2Source } _modify { yield &editor.layer2Source } }
    var layer2Pending: Bool { get { editor.layer2Pending } _modify { yield &editor.layer2Pending } }
    var layer2Running: Bool { get { editor.layer2Running } _modify { yield &editor.layer2Running } }
    var dateStampDate: Date { get { editor.dateStampDate } _modify { yield &editor.dateStampDate } }
    var shootingDataText: String { get { editor.shootingDataText } _modify { yield &editor.shootingDataText } }
    var editingPhotoID: UUID? { get { editor.editingPhotoID } _modify { yield &editor.editingPhotoID } }
    var selectedLocal: UUID? { get { editor.selectedLocal } _modify { yield &editor.selectedLocal } }
    var localMaskFlash: Int { get { editor.localMaskFlash } _modify { yield &editor.localMaskFlash } }
    var editingBaseRecipe: PhotoRecipe? { get { editor.editingBaseRecipe } _modify { yield &editor.editingBaseRecipe } }
    var editingBaseCrop: FrameCrop { get { editor.editingBaseCrop } _modify { yield &editor.editingBaseCrop } }
    var openingPreview: UIImage? { get { editor.openingPreview } _modify { yield &editor.openingPreview } }
    var pickingNeutral: Bool { get { editor.pickingNeutral } _modify { yield &editor.pickingNeutral } }
    var neutralNote: String? { get { editor.neutralNote } _modify { yield &editor.neutralNote } }
    var filmGrid: [String: UIImage] { get { editor.filmGrid } _modify { yield &editor.filmGrid } }
    var filmGridRunning: Bool { get { editor.filmGridRunning } _modify { yield &editor.filmGridRunning } }
    var filmGridTask: Task<Void, Never>? { get { editor.filmGridTask } _modify { yield &editor.filmGridTask } }
    var filmGridKey: String? { get { editor.filmGridKey } _modify { yield &editor.filmGridKey } }
    var hdrAnswer: HDRSessionCurve.Answer? { get { editor.hdrAnswer } _modify { yield &editor.hdrAnswer } }
    var histogram: [[Float]]? { get { editor.histogram } _modify { yield &editor.histogram } }
    var histogramBusy: Bool { get { editor.histogramBusy } _modify { yield &editor.histogramBusy } }
    var histogramAgain: Bool { get { editor.histogramAgain } _modify { yield &editor.histogramAgain } }
    // LibraryStore
    var library: [LibraryPhoto] { get { libraryStore.library } _modify { yield &libraryStore.library } }
    var savedRecipes: [SavedRecipe] { get { libraryStore.savedRecipes } _modify { yield &libraryStore.savedRecipes } }
    var favoriteFilms: [String] { get { libraryStore.favoriteFilms } _modify { yield &libraryStore.favoriteFilms } }
    var libraryBusy: String? { get { libraryStore.libraryBusy } _modify { yield &libraryStore.libraryBusy } }
    var libraryMessage: String? { get { libraryStore.libraryMessage } _modify { yield &libraryStore.libraryMessage } }
    var reimportOffer: ReimportOffer? { get { libraryStore.reimportOffer } _modify { yield &libraryStore.reimportOffer } }
    var clipboardRecipe: PhotoRecipe? { get { libraryStore.clipboardRecipe } _modify { yield &libraryStore.clipboardRecipe } }
    var recipeSourcePhotoID: UUID? { get { libraryStore.recipeSourcePhotoID } _modify { yield &libraryStore.recipeSourcePhotoID } }
    var importFailures: ImportFailures? { get { libraryStore.importFailures } _modify { yield &libraryStore.importFailures } }
    var cullSnoozes: Int { get { libraryStore.cullSnoozes } _modify { yield &libraryStore.cullSnoozes } }
    var batchExporting: Bool { get { libraryStore.batchExporting } _modify { yield &libraryStore.batchExporting } }
    var thumbnailsToDevelop: [UUID] { get { libraryStore.thumbnailsToDevelop } _modify { yield &libraryStore.thumbnailsToDevelop } }
    // CaptureSessionStore
    var developPending: Int { get { capture.developPending } _modify { yield &capture.developPending } }
    var developQueue: [UUID] { get { capture.developQueue } _modify { yield &capture.developQueue } }
    var developRunning: Bool { get { capture.developRunning } _modify { yield &capture.developRunning } }
    var developingIDs: Set<UUID> { get { capture.developingIDs } _modify { yield &capture.developingIDs } }
    var viewfinderLUTs: [String: Data] { get { capture.viewfinderLUTs } _modify { yield &capture.viewfinderLUTs } }
    var cameraRequested: Bool { get { capture.cameraRequested } _modify { yield &capture.cameraRequested } }

    // MARK: - what the app shows


    /// The app's state.
    ///
    /// Named `AppState` rather than `State`: inside a SwiftUI view, `State`
    /// is SwiftUI's own property-wrapper type, and a nested type of the same
    /// name makes every `.failed` in the file ambiguous -- the compiler
    /// resolves it to some other `State` in scope and reports a type error
    /// about a gesture phase, which is nowhere near the problem.
    enum AppState: Equatable {
        case empty
        case importing
        case rendering
        case ready
        case failed(String)
    }

    var state: AppState = .empty {
        didSet {
            if state != oldValue { NSLog("SpektraLab state: %@ -> %@", "\(oldValue)", "\(state)") }
        }
    }

    var statusText = ""























    /// The catalogue, read at launch.
    var catalog = StockCatalog(films: [], papers: [], slides: [], grades: [])










    /// The picked photo, kept so it can be re-decoded at full size for export.
    var pickedItem: PhotosPickerItem?

    var originalTypeHint: UTType?

    /// Original bytes for the full-resolution export; a preview-only
    /// transferable must never replace them.
    var originalData: Data?

    /// The decoded frame in the engine's input space.
    var frame: DecodedFrame?

    /// The photograph's own long/short ratio, before a film gate crops it.
    var naturalAspect: CGFloat = 3.0 / 2.0

    /// Gate and orientation changes re-decode the photograph. Coalesce them so
    /// a slow, older decode can never finish last and restore the previous
    /// direction after the user has picked a new one.
    var effectReloadNeeded = false

    var effectReloadRunning = false

    var sourceGeneration = 0

    // MARK: - the engine


    var engine: SpektraEngine?

    /// The canvas renderer. The view needs it to draw the texture.
    var renderer: CanvasRenderer? = nil

    var device: MTLDevice?

    /// The render loop's state.
    var renderTask: Task<Void, Never>?

    var renderInFlight = false

    var needsRender = false

    var paramsDirty = false



    // MARK: - life cycle


    init() {
        watchHistory()
        guard let device = MTLCreateSystemDefaultDevice() else {
            state = .failed(String(localized: "这台设备没有可用的 Metal 设备"))
            return
        }
        self.device = device

        // The catalogue and the defaults, before the engine: a stock list that
        // depends on the engine's resources is a stock list that is empty when
        // the resources are missing, and an empty list is harder to diagnose
        // than an error.
        let resources = SpektraEngine.defaultResources()
        catalog = StockCatalog.load(resources: resources)
        LibraryBackup.applyPendingRestore()        // a restore prepared last time takes the library's place first
        loadLibrary()
        forgetCameraEVsOnce()
        // Develops unused for a while go (Settings › 冲洗缓存); they are made again when needed.
        let root = libraryRootURL, days = DevelopCache.keepDays
        if days > 0 { Task.detached(priority: .background) { DevelopCache.prune(in: root, olderThanDays: days) } }
        loadClipboardRecipe()
        loadSavedRecipes()


        do {
            let engine = try SpektraEngine(device: device, resources: resources)
            self.engine = engine
            self.renderer = CanvasRenderer(device: device)
            state = .empty
            statusText = String(localized: "就绪 · \(catalog.films.count) 款胶片 · \(catalog.papers.count) 款相纸")
        } catch {
            // The CI build does not ship the resource archive inside the .app:
            // a 15 MB payload makes the side-loading installer fail when it
            // copies the unpacked IPA to its fixed `App.app`, and it reports
            // only "Failed to get bundle ID". The six-entry test bundle
            // installed fine, so the archive is fetched here once instead.
            state = .importing
            statusText = String(localized: "首次启动：正在准备引擎资源…")
            Task { @MainActor in
                await self.prepareResourcesAndStart(device: device)
            }
        }
    }

    /// First-launch path: download the resources, unpack them, start the
    /// engine. Every launch after that finds the unpacked copy in Caches and
    /// never reaches the network.
    func prepareResourcesAndStart(device: MTLDevice) async {
        do {
            let resources = try await SpektraEngine.fetchResourcesRemotely()
            catalog = StockCatalog.load(resources: resources)
            let engine = try SpektraEngine(device: device, resources: resources)
            self.engine = engine
            self.renderer = CanvasRenderer(device: device)
            state = .empty
            statusText = String(localized: "就绪 · \(catalog.films.count) 款胶片 · \(catalog.papers.count) 款相纸")
        } catch {
            state = .failed(error.localizedDescription)
            statusText = String(localized: "资源准备失败")
        }
    }

    /// Puts the previous run's crash on screen, so it does not take another
    /// cycle of "it just closes" to find out what happened.
    func reportPreviousCrash() {
        guard let crash = CrashLog.take() else { return }
        state = .failed(String(localized: "上次异常退出：\(crash)"))
        statusText = String(localized: "上次异常退出 · \(crash)")
    }


    /// 水印's marks on disk.
    @ObservationIgnored lazy var watermarkShelf = WatermarkShelf(root: libraryRoot)



    /// The light table's big lens is up: `MainTabs` covers the tab bar in black.
    var lightTableImmersive = false













    /// The engine's one session is the grid's while it runs: the editor's renders wait (`scheduleRender`).
    var engineLent = false



    var histogramQueue: MTLCommandQueue?



    // MARK: - where the app reopens


    /// "last": where it was; "library"; "camera". Applied at launch and after two minutes away.
    static let reopenKey = "SpektraLab.reopenTo"


    /// The library's 观片台 button: `MainTabs` pushes the light table in.
    var lightTableRequested = false

    /// `collectHandedOver` running.
    var handingOver = false

    var backgroundedAt: Date?

    var launched = false

    func sceneBecameActive() {
        let away = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        pruneExpiredNegatives()
        takeCameraRequestFromIntent()
        Task { await collectHandedOver() }
        guard !launched || away >= 120 else { return }
        launched = true
        let target = UserDefaults.standard.string(forKey: Self.reopenKey)
            ?? (UserDefaults.standard.bool(forKey: "SpektraLab.openToCamera") ? "camera" : "last")
        guard target != "last", !exporting else { return }
        if editingPhotoID != nil { closeEditor() }   // the look is saved as it closes
        if target == "camera" { cameraRequested = true }
    }

    func sceneWentToBackground() { backgroundedAt = Date() }


    /// How the next export is written. Remembered between launches.
    var exportOptions = ExportOptions.load() {
        didSet { if exportOptions != oldValue { exportOptions.save() } }
    }

    /// A file waiting for the share sheet (destination "文件 / 分享").
    var exportedFile: ExportedFile?

    var exportNotice: ExportNotice?

    /// An export holds the engine: the editor is locked and renders wait until it is done.
    var exporting = false

    var exportEstimate: ExportEstimate?

    /// `ExportWriter.detailRatio` of the open photo for a format and quality.
    var estimateRatio: (key: String, value: Double)?

    var estimateTask: Task<Void, Never>?

    var estimatePreview: (identity: String, image: CGImage)?
}

/// Encoding, off the main actor.
enum ExportWriter {
    nonisolated static func write(_ cgImage: CGImage, options: ExportOptions,
                                  sourceData: Data?, gainMap: HDRGainMap.Attachment? = nil, name: String? = nil) throws -> URL {
        let stamp = Self.fileStamp()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name ?? "SpektraCam_\(stamp)").\(options.format.fileExtension)")
        try? FileManager.default.removeItem(at: url)
        let metadata = sourceData.flatMap { Self.metadata(from: $0) } ?? [:]

        // Enable HDR: ImageIO, which takes the gain map beside the picture (Core Image's 10-bit HEIF writer does not).
        let viaImageIO = gainMap != nil && (options.format == .heif || options.format == .jpeg)
        switch options.format {
        case .heif where !viaImageIO:
            try writeHEIF10(cgImage, to: url, options: options, metadata: metadata)
        case .heif, .jpeg, .tiff16, .png:
            guard let destination = CGImageDestinationCreateWithURL(
                url as CFURL, options.format.utType.identifier as CFString, 1, nil) else {
                throw ExportError.encodingFailed
            }
            var properties = metadata
            switch options.format {
            case .jpeg, .heif:
                properties[kCGImageDestinationLossyCompressionQuality] = options.quality
            case .tiff16:
                var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
                tiff[kCGImagePropertyTIFFCompression] = 5   // LZW
                properties[kCGImagePropertyTIFFDictionary] = tiff
            case .png:
                break
            }
            CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
            if viaImageIO, let gainMap { try HDRGainMap.attach(gainMap, to: destination) }
            guard CGImageDestinationFinalize(destination) else {
                try? FileManager.default.removeItem(at: url)
                throw ExportError.encodingFailed
            }
        }
        return url
    }

    /// The encoded size of `cgImage` with these options, in memory, without
    /// metadata. Used for the size estimate.
    /// How many bytes a pixel of this original really costs at its full size, against what its preview-sized
    /// picture suggests: 16 full-resolution tiles from across the frame, encoded as one mosaic, over the preview
    /// scaled up one for one. ~0.5 for a 48 MP phone picture, ~1 for 12 MP (checked on the Mac against real HEIF
    /// exports: within 20 %, the calibration takes the rest). Held to 0.2…1.
    nonisolated static func detailRatio(_ data: Data, options: ExportOptions) -> Double? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                                                       kCGImageSourceThumbnailMaxPixelSize: 1920] as CFDictionary),
              let full = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let e = full.extent, big = Double(e.width * e.height), small = Double(thumb.width * thumb.height)
        guard big > small * 1.5, let thumbBytes = encodedSize(thumb, options: options) else { return 1 }
        let t = CGFloat(384), n = 4
        guard e.width > t * 2, e.height > t * 2 else { return 1 }
        var mosaic = CIImage.empty()
        for i in 0..<n {
            for j in 0..<n {
                let x = e.minX + (e.width - t) * (CGFloat(i) + 0.5) / CGFloat(n)
                let y = e.minY + (e.height - t) * (CGFloat(j) + 0.5) / CGFloat(n)
                let tile = full.cropped(to: CGRect(x: x, y: y, width: t, height: t))
                    .transformed(by: CGAffineTransform(translationX: CGFloat(i) * t - x, y: CGFloat(j) * t - y))
                mosaic = tile.composited(over: mosaic)
            }
        }
        let side = t * CGFloat(n)
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let p3 = CGColorSpace(name: CGColorSpace.displayP3),
              let tiles = context.createCGImage(mosaic.cropped(to: CGRect(x: 0, y: 0, width: side, height: side)),
                                                from: CGRect(x: 0, y: 0, width: side, height: side), format: .RGBA16, colorSpace: p3),
              let tileBytes = encodedSize(tiles, options: options) else { return nil }
        let atFull = Double(tileBytes) * big / Double(side * side)
        let scaledUp = Double(thumbBytes) * big / small
        return min(max(atFull / scaledUp, 0.2), 1)
    }

    nonisolated static func encodedSize(_ cgImage: CGImage, options: ExportOptions) -> Int? {
        switch options.format {
        case .heif:
            guard let space = options.colorSpace.cgColorSpace else { return nil }
            let context = CIContext(options: [.cacheIntermediates: false])
            let ciOptions: [CIImageRepresentationOption: Any] = [
                CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String):
                    options.quality
            ]
            let data: Data? = try? context.heif10Representation(of: CIImage(cgImage: cgImage),
                                                                colorSpace: space,
                                                                options: ciOptions)
            return data?.count
        case .jpeg, .tiff16, .png:
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                data as CFMutableData, options.format.utType.identifier as CFString, 1, nil) else {
                return nil
            }
            var properties: [CFString: Any] = [:]
            if options.format == .jpeg {
                properties[kCGImageDestinationLossyCompressionQuality] = options.quality
            } else if options.format == .tiff16 {
                properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5]
            }
            var image = cgImage
            // The preview is 8-bit; a 16-bit TIFF of it would be half the size
            // of the real one. Widen it so the estimate counts 16 bits.
            if options.format == .tiff16 || options.format == .png, cgImage.bitsPerComponent < 16,
               let widened = widen16(cgImage) {
                image = widened
            }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return data.length
        }
    }

    nonisolated static func widen16(_ image: CGImage) -> CGImage? {
        guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 16, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                                        | CGBitmapInfo.byteOrder16Little.rawValue) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    /// The original file's pixel size, upright.
    nonisolated static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation) ? (height, width) : (width, height)
    }

    /// 10-bit HEIF through Core Image; ImageIO's HEIC writer is 8-bit only.
    nonisolated static func writeHEIF10(_ cgImage: CGImage, to url: URL,
                                                options: ExportOptions,
                                                metadata: [CFString: Any]) throws {
        guard let space = cgImage.colorSpace ?? options.colorSpace.cgColorSpace else {
            throw ExportError.encodingFailed
        }
        var image = CIImage(cgImage: cgImage)
        if !metadata.isEmpty {
            let props = Dictionary(uniqueKeysWithValues:
                metadata.map { (AnyHashable($0.key as String), $0.value) })
            image = image.settingProperties(props)
        }
        let context = CIContext(options: [.workingColorSpace: space,
                                          .cacheIntermediates: false])
        let ciOptions: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String):
                options.quality
        ]
        do {
            try context.writeHEIF10Representation(of: image, to: url,
                                                  colorSpace: space, options: ciOptions)
        } catch {
            throw ExportError.encodingFailed
        }
    }

    /// EXIF, GPS and the camera's make and model from the original file.
    /// The pixels are already upright, so the orientation is reset, and the
    /// source's dimensions are dropped so they cannot contradict the print's.
    nonisolated static func metadata(from data: Data) -> [CFString: Any]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return nil
        }
        var out: [CFString: Any] = [:]
        if var exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif.removeValue(forKey: kCGImagePropertyExifPixelXDimension)
            exif.removeValue(forKey: kCGImagePropertyExifPixelYDimension)
            out[kCGImagePropertyExifDictionary] = exif
        }
        if let gps = all[kCGImagePropertyGPSDictionary] {
            out[kCGImagePropertyGPSDictionary] = gps
        }
        if let aux = all[kCGImagePropertyExifAuxDictionary] {
            out[kCGImagePropertyExifAuxDictionary] = aux
        }
        var tiff: [CFString: Any] = [:]
        if let srcTIFF = all[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            for key in [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel,
                        kCGImagePropertyTIFFDateTime, kCGImagePropertyTIFFArtist,
                        kCGImagePropertyTIFFCopyright] {
                if let value = srcTIFF[key] { tiff[key] = value }
            }
        }
        tiff[kCGImagePropertyTIFFSoftware] = "Spektra Cam"
        tiff[kCGImagePropertyTIFFOrientation] = 1
        out[kCGImagePropertyTIFFDictionary] = tiff
        out[kCGImagePropertyOrientation] = 1
        return out
    }

    nonisolated static func fileStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter.string(from: Date())
    }
}

/// RAW 原始文件字节（ARW/CR3/DNG…）。优先按 `rawImage` 取原始数据；普通照片
/// 回退到 `image`。`PhotosPickerItem.loadTransferable(type: Data.self)` 对于
/// RAW 只能拿到渲染后的位图，拿不到原始字节，所以这里用自定义 Transferable。
///
/// The `importedContentType:` label is the one this SDK expects; the older
/// `importedAs:` is not a parameter of `DataRepresentation` any more, and
/// writing it is a compile error rather than a deprecation.
struct PickedImageData: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .rawImage) { Self(data: $0) }
        DataRepresentation(importedContentType: .image) { Self(data: $0) }
    }
}

/// Saving to the photo library, with the permission the app needs.
enum PhotoLibrary {
    /// Ask for permission and save. Photos keeps JPEG, HEIF and TIFF as they are.
    /// Saves the file into Photos and returns the new asset's id (nil if Photos did not say).
    @discardableResult
    static func saveImage(at url: URL) async throws -> String? {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw ExportError.permissionDenied
        }
        defer { try? FileManager.default.removeItem(at: url) }
        final class Box: @unchecked Sendable { var id: String? }
        let box = Box()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: url, options: nil)
            box.id = request.placeholderForCreatedAsset?.localIdentifier
        }
        return box.id
    }

    /// Moves a print to Photos' Recently Deleted (iOS asks the person first). False if refused or gone.
    static func deleteAsset(_ id: String) async -> Bool { await deleteAssets([id]) > 0 }

    /// Moves pictures to Photos' Recently Deleted (iOS asks first): how many, 0 if none were found, -1 if refused.
    /// Nonisolated on purpose: Photos calls the change block on its own queue (see `deleteFromPhotos`).
    nonisolated static func deleteAssets(_ ids: [String]) async -> Int {
        let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        guard found.count > 0 else { return 0 }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(found) }
            return found.count
        } catch { return -1 }
    }
}

enum ExportError: Error, CustomStringConvertible {
    case permissionDenied
    case encodingFailed
    var description: String {
        switch self {
        case .permissionDenied: String(localized: "没有相册写入权限，请在系统设置里允许")
        case .encodingFailed: String(localized: "照片编码失败，无法导出")
        }
    }
}

/// What the preview shows: the engine's texture, or Layer 2's over the engine's bitmap.
struct PreviewFrame: @unchecked Sendable {
    let texture: MTLTexture?
    let source: Layer2Source?
    let width: Int
    let height: Int
    let elapsedMs: Double
    let progressID: String
}

/// The lowest `os_proc_available_memory()` seen between creation and `stop()`, in MB.
final class MemoryLowWater: @unchecked Sendable {
    let lock = NSLock()
    var low = Int.max
    let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    init() {
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        timer.setEventHandler { [weak self] in
            let free = Int(os_proc_available_memory() >> 20)
            guard let self else { return }
            self.lock.lock(); self.low = min(self.low, free); self.lock.unlock()
        }
        timer.resume()
    }
    func stop() -> Int { timer.cancel(); lock.lock(); defer { lock.unlock() }; return low }
}
