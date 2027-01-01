//  ViewModel.swift — the app's one model: library, editor session, camera, and the engine they share.
//
//  Its state lives in the stores (`Model/Stores/`) and its work in the `ViewModel+…` extensions; this file holds the
//  engine and canvas, start-up, and the export encoder. Renders are coalesced: a change marks the preview stale and
//  one render runs at a time, the newest request replacing any that waits (`ViewModel+Render`).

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
    var historyVersion: Int { get { editor.historyVersion } _modify { yield &editor.historyVersion } }
    var settled: EditSnapshot? { get { editor.settled } _modify { yield &editor.settled } }
    var settleTask: Task<Void, Never>? { get { editor.settleTask } _modify { yield &editor.settleTask } }
    var showingOriginal: Bool { get { editor.showingOriginal } _modify { yield &editor.showingOriginal } }
    var originalTexture: MTLTexture? { get { editor.originalTexture } _modify { yield &editor.originalTexture } }
    var printTexture: MTLTexture? { get { editor.printTexture } _modify { yield &editor.printTexture } }
    var layer2Source: Layer2Source? { get { editor.layer2Source } _modify { yield &editor.layer2Source } }
    var layer2Pending: Bool { get { editor.layer2Pending } _modify { yield &editor.layer2Pending } }
    var layer2Running: Bool { get { editor.layer2Running } _modify { yield &editor.layer2Running } }
    var editingPhotoID: UUID? { get { editor.editingPhotoID } _modify { yield &editor.editingPhotoID } }
    var selectedLocal: UUID? { get { editor.selectedLocal } _modify { yield &editor.selectedLocal } }
    var selectedLocalPart: Int { get { editor.selectedLocalPart } _modify { yield &editor.selectedLocalPart } }
    var localMaskFlash: Int { get { editor.localMaskFlash } _modify { yield &editor.localMaskFlash } }
    var editingBaseRecipe: PhotoRecipe? { get { editor.editingBaseRecipe } _modify { yield &editor.editingBaseRecipe } }
    var editingBaseCrop: FrameCrop { get { editor.editingBaseCrop } _modify { yield &editor.editingBaseCrop } }
    var pickingNeutral: Bool { get { editor.pickingNeutral } _modify { yield &editor.pickingNeutral } }
    var pickingRepair: Bool { get { editor.pickingRepair } _modify { yield &editor.pickingRepair } }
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
    var trash: [TrashedPhoto] { get { libraryStore.trash } _modify { yield &libraryStore.trash } }
    var favoriteFilms: [String] { get { libraryStore.favoriteFilms } _modify { yield &libraryStore.favoriteFilms } }
    var libraryBusy: String? { get { libraryStore.libraryBusy } _modify { yield &libraryStore.libraryBusy } }
    var libraryMessage: String? { get { libraryStore.libraryMessage } _modify { yield &libraryStore.libraryMessage } }
    var reimportOffer: ReimportOffer? { get { libraryStore.reimportOffer } _modify { yield &libraryStore.reimportOffer } }
    var clipboardRecipe: PhotoRecipe? { get { libraryStore.clipboardRecipe } _modify { yield &libraryStore.clipboardRecipe } }
    var clipboardGroups: Set<RecipeGroup> {
        get { libraryStore.clipboardGroups }
        set { libraryStore.clipboardGroups = newValue; RecipeGroup.remember(newValue) }
    }
    var recipeSourcePhotoID: UUID? { get { libraryStore.recipeSourcePhotoID } _modify { yield &libraryStore.recipeSourcePhotoID } }
    var importFailures: ImportFailures? { get { libraryStore.importFailures } _modify { yield &libraryStore.importFailures } }
    var unsaved: String? { get { libraryStore.unsaved } _modify { yield &libraryStore.unsaved } }
    var cullSnoozes: Int { get { libraryStore.cullSnoozes } _modify { yield &libraryStore.cullSnoozes } }
    var batchExporting: Bool { get { libraryStore.batchExporting } _modify { yield &libraryStore.batchExporting } }
    var thumbnailsToDevelop: [UUID] { get { libraryStore.thumbnailsToDevelop } _modify { yield &libraryStore.thumbnailsToDevelop } }
    // CaptureSessionStore
    var developPending: Int { get { capture.developPending } _modify { yield &capture.developPending } }
    var developQueue: [UUID] { get { capture.developQueue } _modify { yield &capture.developQueue } }
    var developRunning: Bool { get { capture.developRunning } _modify { yield &capture.developRunning } }
    var developingIDs: Set<UUID> { get { capture.developingIDs } _modify { yield &capture.developingIDs } }
    var viewfinderLUTs: [String: Data] { get { capture.viewfinderLUTs } _modify { yield &capture.viewfinderLUTs } }
    var shootRequested: CameraMode? { get { capture.shootRequested } _modify { yield &capture.shootRequested } }
    var cameraRequested: Bool { get { capture.cameraRequested } _modify { yield &capture.cameraRequested } }

    // MARK: - what the app shows


    /// What the editor is doing (not `State`: that name is SwiftUI's property wrapper inside views).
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
    /// The engine's own words of the last failure (`words`), for 诊断信息.
    @ObservationIgnored var lastError: String?























    /// The catalogue, read at launch.
    var catalog = StockCatalog(films: [], papers: [], slides: [], grades: [])










    /// The open photo's file type, for decoding it again at export size.
    var originalTypeHint: UTType?

    /// The open photo's original file, which the export decodes at full size (never a preview's bytes).
    var originalData: Data?

    /// The open photo decoded for the preview: linear ProPhoto, as the engine takes it.
    var frame: DecodedFrame?

    /// The original's width / height, before a gate cuts it.
    var naturalAspect: CGFloat = 3.0 / 2.0

    /// A gate or strip change decodes again; a newer change cancels the older decode, so a slow one cannot land
    /// last and bring back the previous shape.
    var effectReloadNeeded = false

    var effectReloadRunning = false

    var sourceGeneration = 0

    // MARK: - the engine


    var engine: SpektraEngine?

    /// Draws the preview texture in the editor's canvas.
    var renderer: CanvasRenderer? = nil

    var device: MTLDevice?

    /// Render loop bookkeeping (`ViewModel+Render`).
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

        // The stocks are read whether or not the engine starts, so a failed start shows its error, not empty lists.
        let resources = SpektraEngine.defaultResources()
        catalog = StockCatalog.load(resources: resources)
        LibraryBackup.applyPendingRestore()        // a restore prepared last time takes the library's place first
        loadLibrary()
        forgetCameraEVsOnce()
        // Develops unused for a while go (Settings › 冲洗缓存); they are made again when needed.
        let root = libraryRootURL, days = DevelopCache.keepDays
        Task.detached(priority: .background) {
            if days > 0 { DevelopCache.prune(in: root, olderThanDays: days) }
            DevelopCache.dropShort(in: root)
            DevelopCache.clearTemporary()
        }
        loadClipboardRecipe()
        loadSavedRecipes()


        do {
            let engine = try SpektraEngine(device: device, resources: resources)
            self.engine = engine
            self.renderer = CanvasRenderer(device: device)
            renderer?.looked = { [weak self] in self?.lookedAt($0) }
            state = .empty
            statusText = String(localized: "就绪 · \(catalog.films.count) 款胶片 · \(catalog.papers.count) 款相纸")
        } catch {
            state = .failed(words(error))
            statusText = String(localized: "资源准备失败")
        }
    }


    /// The shots' file sizes (`negativeBytes`).
    @ObservationIgnored var originalBytes: [UUID: Int64] = [:]
    /// 水印's marks on disk.
    @ObservationIgnored lazy var watermarkShelf = WatermarkShelf(root: libraryRoot)
    @ObservationIgnored lazy var lutShelf = LUTShelf(root: libraryRoot)
    @ObservationIgnored lazy var editPresets = EditPresetShelf(root: libraryRoot)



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
        ShotPlace.away = false
        renderer?.drawAgain()
        if unsaved != nil { saveLibraryManifest(); saveTrash(); storeSavedRecipes() }      // room may have been made meanwhile
        pruneExpiredNegatives()
        takeCameraRequestFromIntent()
        Task { await collectHandedOver() }
        if !launched { resumeDevelops(); resumeRoll() }
        guard !launched || away >= 120 else { return }
        launched = true
        let target = UserDefaults.standard.string(forKey: Self.reopenKey)
            ?? (UserDefaults.standard.bool(forKey: "SpektraLab.openToCamera") ? "camera" : "last")
        guard target != "last", !exporting, !batchExporting else { return }
        if editingPhotoID != nil { closeEditor() }   // the look is saved as it closes
        if target == "camera" { shootRequested = .ask }
    }

    func sceneWentToBackground() {
        backgroundedAt = Date()
        ShotPlace.away = true
        engine?.trimPool()          // what the renders left; the engine's own timer (60 s) stands still from here on
        note(undeveloped: Array(developingIDs))
        // The open photo's look is otherwise written only when the editor closes: iOS may end the app in the
        // background, and every edit since opening went with it.
        if let id = editingPhotoID, let index = library.firstIndex(where: { $0.id == id }) {
            let recipe = currentRecipe
            library[index].recipe = recipe
            if recipe != editingBaseRecipe || crop != editingBaseCrop {
                library[index].isEdited = true
                note(undeveloped: [id])         // its wall picture is made once the editor closes
            }
            saveLibraryManifest()
        }
    }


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

    var estimateTask: Task<Void, Never>?

    /// `exportTiles` as made last, of what, and the film edge as the canvas shows it.
    var estimateTiles: (key: String, image: CGImage, edge: ExportWriter.FilmEdge?)?
}

/// Encoding, off the main actor.
enum ExportWriter {
    /// Encodes the print to a temp file (named `name`, else by the time) with the source's metadata as the options
    /// keep it, and an HDR gain map when given.
    nonisolated static func write(_ cgImage: CGImage, options: ExportOptions,
                                  sourceData: Data?, sourceType: UTType? = nil, gainMap: HDRGainMap.Attachment? = nil, name: String? = nil) throws -> URL {
        let format = options.format
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name ?? "SpektraCam_\(fileStamp())").\(format.fileExtension)")
        try? FileManager.default.removeItem(at: url)
        var metadata = sourceData.flatMap { self.metadata(from: $0, type: sourceType) } ?? [:]
        if options.keepLocation == false { metadata[kCGImagePropertyGPSDictionary] = nil }
        if let dpi = options.printDPI { metadata[kCGImagePropertyDPIWidth] = dpi; metadata[kCGImagePropertyDPIHeight] = dpi }

        // A 10-bit HEIF goes through Core Image, unless it carries a gain map: only ImageIO writes one beside the picture.
        let gain = format == .heif || format == .jpeg ? gainMap : nil
        if format == .heif, gain == nil {
            try writeHEIF10(cgImage, to: url, options: options, metadata: metadata)
            return url
        }
        guard let file = CGImageDestinationCreateWithURL(url as CFURL, format.utType.identifier as CFString, 1, nil) else {
            throw ExportError.encodingFailed
        }
        var properties = metadata
        if format == .jpeg || format == .heif {
            properties[kCGImageDestinationLossyCompressionQuality] = options.quality
        } else if format == .tiff16 {
            var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            tiff[kCGImagePropertyTIFFCompression] = 5                   // LZW
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        CGImageDestinationAddImage(file, cgImage, properties as CFDictionary)
        if let gain { try HDRGainMap.attach(gain, to: file) }
        guard CGImageDestinationFinalize(file) else {
            try? FileManager.default.removeItem(at: url)
            throw ExportError.encodingFailed
        }
        return url
    }

    /// Many tiles, or a sky over grass is badly drawn from (36 of 256 px: 10 % off); not too small, or a smooth picture's
    /// HEIF pays for their seams (128 px: 12 %).
    nonisolated static let tile = 192, tilesAcross = 12
    /// A picture of no more pixels is taken whole.
    nonisolated static let wholePixels = 6_000_000

    /// Where the `i`th tile begins along a side: on a block of 64.
    nonisolated static func tileStart(_ i: Int, of side: CGFloat) -> CGFloat {
        ((side - CGFloat(tile)) * (CGFloat(i) + 0.5) / CGFloat(tilesAcross) / 64).rounded(.down) * 64
    }

    /// 144 tiles of 192 px taken across `full` at its own scale, side by side in one 2304 px square; all of a picture
    /// not much larger than that. They start on the encoders' blocks (64 px, from the top left) as the picture does: a
    /// photograph that is a JPEG or a HEIF already costs up to a third more when its own blocks fall across those.
    nonisolated static func mosaic(_ full: CIImage) -> CIImage {
        let e = full.extent, t = CGFloat(tile), n = tilesAcross
        guard e.width * e.height > CGFloat(wholePixels), min(e.width, e.height) > t else { return full }
        var mosaic = CIImage.empty()
        for i in 0..<n {
            for j in 0..<n {
                let x = e.minX + tileStart(i, of: e.width), y = e.maxY - tileStart(j, of: e.height) - t
                let tile = full.cropped(to: CGRect(x: x, y: y, width: t, height: t))
                    .transformed(by: CGAffineTransform(translationX: CGFloat(i) * t - x, y: CGFloat(j) * t - y))
                mosaic = tile.composited(over: mosaic)
            }
        }
        return mosaic.cropped(to: CGRect(x: 0, y: 0, width: t * CGFloat(n), height: t * CGFloat(n)))
    }

    /// A print with the film edge, and where its pictures lie on it (`SpektraEngine.gates`).
    struct FilmEdge: @unchecked Sendable {
        let print: CGImage
        let gates: [[CGPoint]]
        /// The look's grain, 1 = the film's own.
        let grain: Double

        /// How the edge's bytes grow with the file's side, as a power: a HEIF's or JPEG's outlines with the side, the grain
        /// with nearly the area (measured, 12 and 48 MP, 7 films: 0.8…1.3 without grain, 1.4…1.8 at 0.4, 1.5…2.2 at 1).
        static func growth(grain: Double, lossy: Bool) -> Double { lossy ? 1.1 + 0.7 * min(max(grain, 0), 1).squareRoot() : 2 }

        /// The bytes the edge alone takes in a file `scale` times as long on a side: `print`'s, its pictures blackened. It
        /// costs the same round any picture.
        func bytes(scaledBy scale: Double, options: ExportOptions) -> Double? {
            let (w, h) = (print.width, print.height)
            guard let space = print.colorSpace, !gates.isEmpty,
                  let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 16, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
            else { return nil }
            context.draw(print, in: CGRect(x: 0, y: 0, width: w, height: h))
            context.setFillColor(gray: 0, alpha: 1)
            var black = 0.0                         // the pictures' share of the print
            for gate in gates {
                let at = gate.map { CGPoint(x: $0.x * CGFloat(w), y: (1 - $0.y) * CGFloat(h)) }
                context.addLines(between: at)
                context.fillPath()
                black += abs(zip(gate, gate.dropFirst() + gate.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }) / 2
            }
            guard let edge = context.makeImage(), let all = encodedSize(edge, options: options) else { return nil }
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            guard let nothing = context.makeImage().flatMap({ encodedSize($0, options: options) }) else { return nil }
            return max(Double(all) - Double(nothing) * black, 0) * pow(scale, Self.growth(grain: grain, lossy: options.format.usesQuality))
        }
    }

    /// The encoded size of `cgImage` with these options, in memory, without metadata. Used for the size estimate.
    /// With a gain map as `write` does it: ImageIO's file, the HEIF too.
    nonisolated static func encodedSize(_ cgImage: CGImage, options: ExportOptions, gainMap: HDRGainMap.Attachment? = nil) -> Int? {
        switch options.format {
        case .heif where gainMap == nil:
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
        case .heif, .jpeg, .tiff16, .png:
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                data as CFMutableData, options.format.utType.identifier as CFString, 1, nil) else {
                return nil
            }
            var properties: [CFString: Any] = [:]
            if options.format.usesQuality {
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
            if let gainMap { try? HDRGainMap.attach(gainMap, to: destination) }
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
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let header = source.flatMap(headerSize)
        // A RAW's size is LibRaw's: iOS gives many makers' embedded preview's (a Panasonic's 1920 × 1440 for 5184 × 3888,
        // Fujifilm, Olympus), none at all (Leaf, Phase One), or calls the file a TIFF (Hasselblad, Mamiya).
        let type = source.flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) }, isRAW = type?.conforms(to: .rawImage) == true
        var width = 0, height = 0
        guard isRAW || header == nil || type == .tiff, SPKLibRawSize(data, &width, &height),
              isRAW || width * height > header.map({ $0.width * $0.height }) ?? 0 else { return header }
        return (width, height)
    }

    private nonisolated static func headerSize(_ source: CGImageSource) -> (width: Int, height: Int)? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation) ? (height, width) : (width, height)
    }

    /// The photograph as a full-size decode has it: the file's size, or — a RAW's header may give its preview's — the shape decoded.
    nonisolated static func photographSize(of data: Data, decoded: DecodedFrame) -> PixelSize {
        let own = PixelSize(width: decoded.width, height: decoded.height)
        guard let file = pixelSize(of: data),
              abs(Double(file.width * own.height) / Double(file.height * own.width) - 1) < 0.005 else { return own }
        return PixelSize(width: file.width, height: file.height)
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
    nonisolated static func metadata(from data: Data, type: UTType? = nil) -> [CFString: Any]? {
        guard let all = ImageDecoder.properties(of: data, type: type) else { return nil }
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

/// What the Photos picker hands over: the RAW of a RAW + JPEG pair when there is one, else the image as stored.
/// (`Data.self` would give a RAW's rendered picture, not its file.)
struct PickedImageData: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .rawImage) { Self(data: $0) }
        DataRepresentation(importedContentType: .image) { Self(data: $0) }
    }
}

/// Writing to and deleting from the system Photos library. The change blocks run on Photos' own queue, so these
/// stay nonisolated (written inside main-actor code they trip Swift's executor check and crash).
enum PhotoLibrary {
    /// Adds a finished file to Photos (then deletes the temp file) and returns the new asset's id.
    @discardableResult
    nonisolated static func saveImage(at url: URL) async throws -> String? {
        defer { try? FileManager.default.removeItem(at: url) }
        guard [.authorized, .limited].contains(await PHPhotoLibrary.requestAuthorization(for: .addOnly)) else {
            throw ExportError.permissionDenied
        }
        final class Created: @unchecked Sendable { var id: String? }
        let created = Created()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: url, options: nil)
            created.id = request.placeholderForCreatedAsset?.localIdentifier
        }
        return created.id
    }

    /// Old prints to Recently Deleted (iOS asks first). False: they are still there — no access to Photos (an export only
    /// asks to add), or the answer was no.
    static func removePrints(_ ids: [String]) async -> Bool {
        guard await PhotoAssets.authorize() else { return false }
        let gone = await deleteAssets(ids)
        return gone > 0 || gone == 0 && PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized   // deleted there before
    }

    /// Moves assets to Recently Deleted (iOS asks first): how many went, 0 if none was found, −1 if refused.
    nonisolated static func deleteAssets(_ ids: [String]) async -> Int {
        let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        guard found.count > 0 else { return 0 }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(found) }
            return found.count
        } catch { return -1 }
    }
}

enum ExportError: LocalizedError {
    case permissionDenied, encodingFailed

    var errorDescription: String? {
        self == .permissionDenied ? String(localized: "没有相册写入权限，请在系统设置里允许")
                                  : String(localized: "照片编码失败，无法导出")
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
    /// The zoom's detail through the same 后期.
    var detail: EnginePart.Picture? = nil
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
