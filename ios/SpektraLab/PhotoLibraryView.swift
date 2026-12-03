//  PhotoLibraryView.swift — the wall the app opens to.
//
//  The editor is a place you visit, not the app's front door. Importing fills
//  this wall; tapping a print opens it in the editor; going back saves the look
//  and refreshes its thumbnail. Recipes are copied from one print and pasted
//  onto a multi-selection, like a contact sheet with one grade.

import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(ViewModel.self) var model
    @Environment(\.scenePhase) var scenePhase

    var body: some View {
        Group {
            if (model.editingPhotoID != nil || model.openingPreview != nil) && !model.batchExporting {
                EditorView()
                    .transition(.opacity.combined(with: .scale(scale: 1.015)))
            } else {
                MainTabs()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: model.editingPhotoID)
        .preferredColorScheme(.dark)
        // A photo or RAW sent from another app ("Open in" / "Copy to SpektraLab"): imported like a file; its Inbox copy
        // goes once it is in the library.
        .onOpenURL { url in
            Task { @MainActor in
                await model.importFiles(from: [url])
                if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { model.sceneBecameActive(); AutoBackup.shared.run(); UpdateCheck.shared.check() }
            if phase == .background { AutoBackup.shared.run(background: true) }
            if phase == .background { model.sceneWentToBackground() }
        }
#if DEBUG
        .task {
            let environment = ProcessInfo.processInfo.environment
            // UI tests only. Without this guard every Debug launch opened the wall's first photo.
            guard environment.keys.contains(where: { $0.hasPrefix("SPEKTRAFILM_UI_TEST") }) else { return }
            let libraryPaths = (environment["SPEKTRAFILM_UI_TEST_LIBRARY_PATHS"] ?? "")
                .split(separator: "|")
                .map { URL(fileURLWithPath: String($0)) }
            if !libraryPaths.isEmpty {
                await model.importFiles(from: libraryPaths)
            } else if let path = environment["SPEKTRAFILM_UI_TEST_PATH"], !path.isEmpty,
                      model.library.isEmpty {
                await model.importFile(from: URL(fileURLWithPath: path))
            }
            if environment["SPEKTRAFILM_UI_TEST_IMPORT_ONLY"] != "1",
               let first = model.library.first {
                await model.openLibraryPhoto(first.id)
            }
            if let value = environment["SPEKTRAFILM_UI_TEST_CLOSE_AFTER"],
               let seconds = Double(value) {
                try? await Task.sleep(for: .seconds(seconds))
                model.closeEditor()
                try? await Task.sleep(for: .seconds(2))
            }
            if environment["SPEKTRAFILM_UI_TEST_COPY_FIRST"] == "1",
               let first = model.library.first {
                model.copyRecipe(from: first.id)
                try? await Task.sleep(for: .seconds(1))
            }
            // LibRaw vs Core Image on the library's RAW photos: frame and exposure (log-average luminance), in the log.
            if let n = environment["SPEKTRAFILM_UI_TEST_LIBRAW_CHECK"].flatMap(Int.init) {
                func logAverage(_ f: DecodedFrame) -> Double {
                    f.pixels.withUnsafeBufferPointer { p in
                        var s = 0.0, c = 0
                        for i in stride(from: 0, to: f.width * f.height, by: 5) {
                            s += log(max(0.288 * Double(p[i * 3]) + 0.712 * Double(p[i * 3 + 1]), 1e-5)); c += 1
                        }
                        return s / Double(max(c, 1))
                    }
                }
                var checked = 0
                // The system library's RAW album (read only).
                var sources: [(name: String, load: () async -> (Data, UTType)?)] = []
                if let album = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumRAW, options: nil).firstObject {
                    let assets = PHAsset.fetchAssets(in: album, options: nil)
                    for i in 0..<min(assets.count, n) {
                        let asset = assets.object(at: i)
                        sources.append((asset.localIdentifier, {
                            guard let got = try? await PhotoAssets.originalData(asset),
                                  let type = got.type.flatMap(UTType.init), type.conforms(to: .rawImage) else { return nil }
                            return (got.data, type)
                        }))
                    }
                }
                for source in sources where checked < n {
                    guard let (data, type) = await source.load() else { continue }
                    let photo = (name: source.name, x: 0)
                    checked += 1
                    let result = await Task.detached { () -> String in
                        do {
                            let ci = try ImageDecoder.decode(data: data, maxLongEdge: 1024, typeHint: type)
                            let lr = try ImageDecoder.debugLibRaw(data: data, typeHint: type, maxLongEdge: 1024)
                            let ev = (logAverage(lr) - logAverage(ci)) / log(2)
                            let aspect = (Double(lr.width) / Double(lr.height)) / (Double(ci.width) / Double(ci.height))
                            return String(format: "CI %dx%d LibRaw %dx%d aspect ratio %.4f exposure %+.2f EV",
                                          ci.width, ci.height, lr.width, lr.height, aspect, ev)
                        } catch { return "failed: \(error.localizedDescription)" }
                    }.value
                    NSLog("SpektraLab LIBRAW_CHECK %@ (%@, %d MB): %@", photo.name, type.identifier, data.count >> 20, result)
                }
                NSLog("SpektraLab LIBRAW_CHECK done, %d RAW", checked)
            }
            // Viewfinder calibration from the camera itself: the video frame at the shutter against the ProRAW shot.
            if let n = environment["SPEKTRAFILM_UI_TEST_VF_SHOT"].flatMap(Int.init) {
                let camera = CameraController.shared
                let latest = DebugLatestFrame()
                try? await Task.sleep(for: .seconds(3))
                model.cameraRequested = true                  // the camera page runs the camera
                try? await Task.sleep(for: .seconds(4))
                camera.setFormat(.proRAW)
                camera.onFrame = PhotoLibraryView.debugFrameKeeper(latest)     // after the camera page set its own
                try? await Task.sleep(for: .seconds(1))
                var pairs: [(a: [Float], s: [Float])] = []
                for _ in 0..<n {
                    // Taken back each time: the camera page sets its own when it (re)appears.
                    camera.onFrame = PhotoLibraryView.debugFrameKeeper(latest)
                    try? await Task.sleep(for: .seconds(0.5))
                    let frame = latest.lock.withLock { latest.frame }
                    guard let frame else { NSLog("SpektraLab VF_SHOT: no video frame (onFrame %@)", camera.onFrame == nil ? "nil" : "set"); continue }
                    let shot: CameraController.Shot
                    do { shot = try await camera.capture(.proRAW, flash: .off) } catch { NSLog("SpektraLab VF_SHOT capture: %@", "\(error)"); continue }
                    NSLog("SpektraLab VF_SHOT frame %.0fx%.0f, shot %d KB", frame.extent.width, frame.extent.height, shot.data.count >> 10)
                    let meters = await Task.detached { ImageDecoder.debugMeterCompare(frame: frame, data: shot.data, method: "protect_highlights") }.value
                    NSLog("SpektraLab VF_SHOT meter: %@", meters)
                    if let pair = await Task.detached(operation: {
                        ImageDecoder.debugApplePair(data: shot.data, typeHint: .rawImage, longEdge: 192, picture: frame) }).value {
                        pairs.append(pair)
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
                camera.onFrame = nil
                NSLog("SpektraLab VF_SHOT %@", ImageDecoder.debugFitLook(pairs))
            }
            // Timing: open the first N photos one after another (logs "SpektraLab timing open").
            if let n = environment["SPEKTRAFILM_UI_TEST_OPEN_EACH"].flatMap(Int.init) {
                let from = environment["SPEKTRAFILM_UI_TEST_OPEN_FROM"].flatMap(Int.init) ?? 0
                for photo in model.library.dropFirst(from).prefix(n) {
                    if environment["SPEKTRAFILM_UI_TEST_WARM"] == "1" {
                        await model.warmPreviewFrame(photo.id)       // as the viewer does while a photo is shown
                        try? await Task.sleep(for: .seconds(1))
                    }
                    await model.openLibraryPhoto(photo.id)
                    try? await Task.sleep(for: .seconds(1.5))
                    model.closeEditor()
                    try? await Task.sleep(for: .seconds(2.5))
                }
                NSLog("SpektraLab timing: OPEN_EACH done")
            }
            if environment["SPEKTRAFILM_UI_TEST_PASTE_ALL"] == "1" {
                await model.pasteRecipe(to: Set(model.library.map(\.id)))
            }
        }
#endif
    }
}

struct PhotoLibraryView: View {
    @Environment(ViewModel.self) var model
    @ObservedObject var updates = UpdateCheck.shared
    @State var pickerItems: [PhotosPickerItem] = []
    @State var showingFileImporter = false
    @State var selecting = false
    @State var selected: Set<UUID> = []
    /// Long-press-and-slide selection: each tile's frame in the wall, and the slide under way.
    @State var tileFrames: [UUID: CGRect] = [:]
    @State var slide: SlideRun?
    struct SlideRun { var order: [UUID]; var anchor: Int; var adding: Bool; var base: Set<UUID> }
    @State var pairing: PairSpec?
    /// The pair photo `pairing` remakes (编辑双拼), nil for a new pair.
    @State var pairReplacing: UUID?
    /// 多重曝光 being set up, and the double exposure it remakes (nil = a new one).
    @State var doubling: DoubleSpec?
    @State var doubleReplacing: UUID?
    /// 查看: the photo tapped, and the wall's order to swipe through.
    struct Viewing: Identifiable { let id: UUID; let ids: [UUID] }
    @State var viewing: Viewing?
    /// 对比: two selected photos.
    struct Comparing: Identifiable { let ids: [UUID]; var id: String { ids.map(\.uuidString).joined() } }
    @State var comparing: Comparing?
    @State var showingPicker = false
    @Environment(\.scenePhase) var scenePhase
    @State var showingSettings = false
    @State var culling = false
    /// Tiles a row: 2…5, pinched on the wall.
    @AppStorage("SpektraLab.libraryColumns") var columnCount = 3
    /// The zoom levels a pinch steps through, as Photos does: tiles a row.
    static let levels = [1, 2, 3, 4, 5, 7, 10, 14]
    /// The level a pinch started from.
    @State var pinchStart: Int?
    /// Dense levels: no labels, a section a month.
    var dense: Bool { columnCount >= 7 }
    /// "all", "imported", "captured", "favorite", "raw", "edited", "pair", or "film:<id>".
    @AppStorage("SpektraLab.libraryFilter") var filter = "all"
    /// The wall's order: "shot" (when taken), "added" (when it joined the library), "film" (by film name).
    @AppStorage("SpektraLab.librarySort") var sort = "added"
    @AppStorage("SpektraLab.librarySortOldestFirst") var oldestFirst = false
    /// "app": the wall is SpektraLab's own; "photos": the system library, read in place, is a view too.
    @AppStorage("SpektraLab.librarySource") var source = "app"
    var showingSystemPhotos: Bool { source == "photos" && filter == "photos" }
    @StateObject var photosFeed = PhotosFeed()
    /// System photos picked in the 系统相册 view, in the order tapped (a pair reads left to right).
    @State var selectedAssets: [String] = []
    @State var deleteIDs: Set<UUID> = []
    @State var showingDelete = false
    /// The export button's question: these photos, in wall order, waiting for 导出 or 取消.
    @State var exportQuestion: [UUID]?
    @State var exportSettingsOpen = false
    /// 照片信息 open for this photo.
    @State var infoFor: UUID?
    /// A narrow phone: the selection bar's two-photo actions show their icons only, so 粘贴 keeps its room.

    var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: dense ? 1 : 2, alignment: .top), count: min(max(columnCount, 1), 14))
    }

    var selectablePhotoIDs: Set<UUID> {
        Set(visiblePhotos.map(\.id))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            LabBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    if let recipe = model.clipboardRecipe {
                        clipboardBanner(recipe)
                    }
                    if !selecting, let u = updates.available {
                        updateBanner(u)
                    }
                    if !selecting, let r = model.cullReminder {
                        cullBanner(r)
                    }
                    if showingSystemPhotos {
                        sectionHeader
                        PhotosWall(model: model, feed: photosFeed, selecting: selecting, selected: $selectedAssets,
                                   columnCount: min(max(columnCount, 1), 14))
                    } else if model.library.isEmpty {
                        // The chips stay while 系统相册 is on: without them an empty 全部 had no way back.
                        if source == "photos" { sectionHeader }
                        emptyState
                    } else {
                        sectionHeader
                        // The wall runs nearly edge to edge (2 pt) so three tiles a row are as large as they can be.
                        wall.padding(.horizontal, -12)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, selecting ? 148 : 100)   // clear of the camera button
            }
            .scrollIndicators(.hidden)
            // Photos scrolling under the status bar fade out instead of showing through it.
            .overlay(alignment: .top) {
                GeometryReader { g in
                    LinearGradient(colors: [Color.labInk, Color.labInk.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: g.safeAreaInsets.top + 18)
                        .offset(y: -g.safeAreaInsets.top)
                }
                .allowsHitTesting(false)
            }
            // Pinch the wall for more or fewer tiles a row.
            // Pinch as in Photos: the wall steps through its levels while the fingers move (spread = bigger tiles).
            .simultaneousGesture(MagnifyGesture()
                .onChanged { v in
                    let levels = Self.levels
                    let start = pinchStart ?? (levels.firstIndex(of: columnCount) ?? levels.firstIndex { $0 >= columnCount } ?? 2)
                    pinchStart = start
                    let steps = Int((-log(v.magnification) / log(1.4)).rounded())
                    let next = levels[min(max(start + steps, 0), levels.count - 1)]
                    if next != columnCount { withAnimation(.snappy(duration: 0.22)) { columnCount = next } }
                }
                .onEnded { _ in pinchStart = nil })

            if selecting {
                Group { if showingSystemPhotos { photosSelectionBar } else { selectionBar } }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(2)
            } else {
                cameraButton
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 6)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                    .zIndex(2)
            }

            if let message = model.libraryMessage {
                toast(message)
                    .padding(.horizontal, 20)
                    .padding(.bottom, selecting ? 128 : 96)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
            }

            if let busy = model.libraryBusy {
                busyOverlay(busy)
                    .transition(.opacity)
                    .zIndex(4)
            }
        }
        .animation(.snappy(duration: 0.28), value: selecting)
        .animation(.snappy(duration: 0.22), value: selected)
        .sheet(isPresented: $showingSettings) { SettingsView(model: model) }
        .fullScreenCover(isPresented: $culling) { CullView(model: model) }
        .fullScreenCover(item: $viewing) { v in
            PhotoViewer(model: model, ids: v.ids, current: v.id) { _ in }
        }
        .fullScreenCover(item: $comparing) { c in PhotoCompare(model: model, ids: c.ids) }
        .task(id: model.library.count) { await model.fillCaptureDates() }
        .onAppear { model.pruneDeletedAssets() }
        .onChange(of: scenePhase) { _, phase in
            // Back from Photos, where a photo may have been deleted.
            if phase == .active { model.pruneDeletedAssets() }
        }
        .sheet(item: $doubling) { spec in
            DoubleSheet(model: model, spec: spec, replacing: doubleReplacing) { selected.removeAll() }
                .onDisappear { doubleReplacing = nil }
        }
        .sheet(item: $pairing) { spec in
            PairSheet(model: model, spec: spec, replacing: pairReplacing) { selected.removeAll() }
                .onDisappear { pairReplacing = nil }
        }
        .animation(.snappy(duration: 0.22), value: model.libraryMessage)
        .animation(.easeInOut(duration: 0.18), value: model.libraryBusy)
        .sensoryFeedback(.selection, trigger: selected)
        .fileImporter(isPresented: $showingFileImporter,
                      allowedContentTypes: [.image, .rawImage, .folder],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { @MainActor in await model.importFiles(from: urls) }
        }
        .alert(model.importFailures.map { String(localized: "\($0.lines.count) 张没能导入") } ?? "",
               isPresented: Binding(get: { model.importFailures != nil }, set: { if !$0 { model.importFailures = nil } }),
               presenting: model.importFailures) { _ in
            Button(String(localized: "好")) {}
        } message: { f in
            Text(f.summary + "\n\n" + f.lines.joined(separator: "\n"))
        }
        .confirmationDialog(String(localized: "这 \(model.reimportOffer?.count ?? 0) 张都导入过了"),
                            isPresented: Binding(get: { model.reimportOffer != nil }, set: { if !$0 { model.reimportOffer = nil } }),
                            titleVisibility: .visible, presenting: model.reimportOffer) { offer in
            Button(String(localized: "再导入一次")) { Task { @MainActor in await model.importFiles(from: offer.urls, again: true) } }
            Button(String(localized: "取消"), role: .cancel) {}
        } message: { _ in
            Text(String(localized: "会作为新照片再加进底片，已有的不受影响。"))
        }
        .confirmationDialog(String(localized: "导出选中的 \(exportQuestion?.count ?? 0) 张？"),
                            isPresented: Binding(get: { exportQuestion != nil }, set: { if !$0 { exportQuestion = nil } }),
                            titleVisibility: .visible) {
            let ids = exportQuestion ?? []
            let before = model.previousPrints(of: ids)
            if before.count > 0 {
                // As the editor's export asks for one photo: replace the old prints, or keep both.
                Button(String(localized: "导出，替换旧的 \(before.count) 张成片")) { batchExport(ids, replacingOld: true); exportQuestion = nil }
                Button(String(localized: "导出，旧成片也保留")) { batchExport(ids); exportQuestion = nil }
            } else {
                Button(String(localized: "导出 \(ids.count) 张")) { batchExport(ids); exportQuestion = nil }
            }
            Button(String(localized: "更改导出格式…")) { exportQuestion = nil; exportSettingsOpen = true }
            Button(String(localized: "取消"), role: .cancel) { exportQuestion = nil }
        } message: {
            let ids = exportQuestion ?? []
            let before = model.previousPrints(of: ids)
            let quality = model.exportOptions.format.usesQuality
                ? String(localized: " · 质量 \(Int((model.exportOptions.quality * 100).rounded()))") : ""
            let format = String(localized: "格式：\(model.exportOptions.format.title) · \(model.exportOptions.colorSpace.title)\(quality)（在编辑页的“导出”里改）。")
            let old: String = before.count == 0 ? String(localized: "这几张都还没导出过。")
                : String(localized: "其中 \(before.count) 张已经导出过，“照片”里有它们的成片") + (before.changed > 0
                    ? String(localized: "；\(before.changed) 张在导出后又改过，新成片会和旧的不一样。")
                    : String(localized: "，导出后都没改过，新成片和旧的一样。")) + String(localized: "替换会把旧的移到“最近删除”。")
            Text(String(localized: "每张按自己的配方冲洗，存到“照片”。") + old + "\n" + format)
        }
        .sheet(isPresented: Binding(get: { infoFor != nil }, set: { if !$0 { infoFor = nil } })) {
            if let infoFor { InfoSheet(model: model, id: infoFor) }
        }
        .sheet(isPresented: $exportSettingsOpen) { ExportSettingsSheet(model: model) }
        .confirmationDialog(String(localized: "删除这些照片？"),
                            isPresented: $showingDelete,
                            titleVisibility: .visible) {
            let inPhotos = model.photosAssets(of: deleteIDs)
            Button(String(localized: "只从底片删除 \(deleteIDs.count) 张"), role: .destructive) {
                model.deletePhotos(deleteIDs)
                selected.subtract(deleteIDs)
                deleteIDs = []
                if model.library.isEmpty { selecting = false }
            }
            let prints = model.printAssets(of: deleteIDs)
            // Only the exported prints, the originals left in Photos (an imported photo's original is the owner's own
            // picture; deleting both took it too).
            if !prints.isEmpty, prints.count < inPhotos.count {
                Button(String(localized: "同时删除导出的成片（\(prints.count) 张），保留原片"), role: .destructive) {
                    deleteWithPhotos(prints)
                }
            }
            if !inPhotos.isEmpty {
                // Also the originals / prints these have in Photos (iOS asks once more).
                Button(prints.isEmpty || prints.count == inPhotos.count
                       ? String(localized: "同时从“照片”删除（\(inPhotos.count) 张）")
                       : String(localized: "同时删除原片和成片（\(inPhotos.count) 张）"), role: .destructive) {
                    deleteWithPhotos(inPhotos)
                }
            }
            Button(String(localized: "取消"), role: .cancel) { deleteIDs = [] }
        } message: {
            Text(model.photosAssets(of: deleteIDs).isEmpty
                 ? String(localized: "原图和缩略图会从 Spektra Cam 的底片库移除，不影响系统相册。")
                 : String(localized: "这些照片在“照片”里还有原片或冲洗好的成片。“只从底片删除”不动“照片”；“保留原片”只删导出的成片；“同时删除”会把它们移到“最近删除”（iOS 会再确认一次，30 天内可恢复）。"))
        }
        .task(id: model.libraryMessage) {
            guard model.libraryMessage != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            model.clearLibraryMessage()
        }
    }

    // MARK: - header

    var header: some View {
        VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "SPEKTRA CAM · 暗房"))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(1.6)
                    .foregroundStyle(Color.labRed.opacity(0.9))
                Text(selecting ? String(localized: "选择照片") : String(localized: "底片"))
                    .font(.system(size: 36, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(Color.labCream)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            LabGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    if !model.library.isEmpty {
                        headerButton(selecting ? "xmark" : "checkmark.circle", selecting ? String(localized: "结束选择") : String(localized: "选择照片")) {
                            withAnimation(.snappy(duration: 0.2)) {
                                selecting.toggle()
                                if !selecting { selected.removeAll(); selectedAssets.removeAll() }
                            }
                        }
                    }
                    if !selecting {
                        Menu {
                            Button { showingPicker = true } label: { Label(String(localized: "从“照片”选…"), systemImage: "photo.on.rectangle") }
                            Button { showingFileImporter = true } label: { Label(String(localized: "从文件 / 存储卡导入…"), systemImage: "sdcard") }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.labCream)
                                .frame(width: 44, height: 44)
                                .labGlassInteractive(in: Circle())
                        }
                        .accessibilityLabel(String(localized: "导入照片"))
                        headerButton("light.panel", String(localized: "观片台")) { model.lightTableRequested = true }
                        headerButton("gearshape", String(localized: "设置")) { showingSettings = true }
                    }
                }
            }
        }
        // The stats on a line of their own, the full width: beside four buttons they were cut short.
        Text(subtitle)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(Color.labCream.opacity(0.5))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .padding(.top, 2)
        .photosPicker(isPresented: $showingPicker, selection: $pickerItems, maxSelectionCount: 100,
                      matching: .images, photoLibrary: .shared())
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { @MainActor in
                await model.importPickedItems(items)
                pickerItems = []
            }
        }
    }

    /// The way to the camera: a shutter at the bottom of the wall (no tab bar since 2026-11-17).
    var cameraButton: some View {
        Button { model.cameraRequested = true } label: {
            ZStack {
                Circle().strokeBorder(Color.labCream.opacity(0.9), lineWidth: 3)
                Circle().fill(Color.labRed).padding(7)
                Image(systemName: "camera.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.labInk)
            }
            .frame(width: 68, height: 68)
            .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "拍摄"))
    }

    /// Deletes these pictures from Photos (iOS asks once more), then the photos from the library.
    func deleteWithPhotos(_ assets: [String]) {
        let ids = deleteIDs
        deleteIDs = []
        Task { @MainActor in
            if await model.deleteFromPhotos(assets) {
                model.deletePhotos(ids)
                selected.subtract(ids)
                if model.library.isEmpty { selecting = false }
            }
        }
    }

    func headerButton(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.labCream)
                .frame(width: 44, height: 44)
                .labGlassInteractive(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    var subtitle: String {
        let edited = model.library.filter(\.isEdited).count
        if model.library.isEmpty { return String(localized: "导入一组照片，统一调色") }
        if selecting {
            return selected.isEmpty ? String(localized: "轻点照片进行多选") : String(localized: "已选 \(selected.count) 张 · 共 \(model.library.count) 张")
        }
        let today = model.library.filter { $0.captured && Calendar.current.isDateInToday($0.createdAt) }.count
        return String(localized: "\(model.library.count) 张") + (today > 0 ? String(localized: " · 今天拍了 \(today) 张") : "") + String(localized: " · \(edited) 张已调色")
    }

}

#if DEBUG
final class DebugLatestFrame: @unchecked Sendable { let lock = NSLock(); var frame: CIImage? }

extension PhotoLibraryView {
    /// Runs on the camera's video queue (nonisolated, or Swift's executor check traps).
    nonisolated static func debugFrameKeeper(_ latest: DebugLatestFrame) -> (CVPixelBuffer) -> Void {
        { buffer in
            let image = CIImage(cvPixelBuffer: buffer)
            // Copied out of the pool's buffer at once.
            let copy = CIContext().createCGImage(image, from: image.extent, format: .RGBA16,
                                                 colorSpace: CGColorSpace(name: CGColorSpace.sRGB)).map { CIImage(cgImage: $0) }
            latest.lock.withLock { latest.frame = copy }
        }
    }
}
#endif
