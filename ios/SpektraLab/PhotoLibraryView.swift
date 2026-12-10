//  PhotoLibraryView.swift — 底片, the wall of photos the app opens to: header, filter chips, the wall in sections,
//  selection and its actions. Tapping a photo opens the viewer; the editor is reached from there.

import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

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
    @State var showingTrash = false
    @State var choosingPasteParts = false
    /// Tiles a row: 2…5, pinched on the wall.
    @AppStorage("SpektraLab.libraryColumns") var columnCount = 3
    @Environment(\.labWindowWidth) var windowWidth
    /// The zoom levels a pinch steps through, as Photos does: tiles a row.
    static let levels = [1, 2, 3, 4, 5, 7, 10, 14]
    /// The level a pinch started from.
    @State var pinchStart: Int?
    /// The window's right safe inset: the open iPhone Duo's status bar strip (see `sideRail`).
    @State var trailingInset: CGFloat = 0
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
        Array(repeating: GridItem(.flexible(), spacing: dense ? 1 : 2, alignment: .top), count: LabLayout.tilesPerRow(columnCount, width: windowWidth))
    }

    var selectablePhotoIDs: Set<UUID> {
        Set(visiblePhotos.map(\.id))
    }

    // AnyView below on purpose: in a Debug build the whole nested view value of this page sat in one stack frame and
    // overflowed the phone's 1 MB main-thread stack at launch (2026-12-07; the simulator's larger stack hid it).
    var body: some View {
        withDialogs(withSheets(page))
            .animation(.snappy(duration: 0.28), value: selecting)
            .animation(.snappy(duration: 0.22), value: selected)
            .animation(.snappy(duration: 0.22), value: model.libraryMessage)
            .animation(.easeInOut(duration: 0.18), value: model.libraryBusy)
            .sensoryFeedback(.selection, trigger: selected)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailingInset = $0 }
            .task(id: model.library.count) { await model.fillCaptureDates() }
            .onAppear { model.pruneDeletedAssets() }
            .onChange(of: scenePhase) { _, now in
                if now == .active { model.pruneDeletedAssets() }   // back from Photos, where one may have been deleted
            }
            .task(id: model.libraryMessage) {
                guard model.libraryMessage != nil else { return }
                try? await Task.sleep(for: .seconds(3))
                model.clearLibraryMessage()
            }
    }

    /// Black (as the camera: no tint under the status bar), the scrolling wall, and what floats over it.
    var page: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            AnyView(scroller)
            AnyView(bottomControls)
            if let message = model.libraryMessage {
                toast(message)
                    .padding(EdgeInsets(top: 0, leading: 20, bottom: selecting ? 128 : 96, trailing: 20))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
            }
            if let busy = model.libraryBusy {
                busyOverlay(busy).transition(.opacity).zIndex(4)
            }
        }
        .overlay(alignment: .trailing) {
            // On a wide right inset (the folded Duo's status bar strip) the buttons stand in it as a rail.
            if sideRail {
                AnyView(railView)
                    .offset(x: trailingInset)
                    .ignoresSafeArea(edges: [.top, .bottom])
            }
        }
    }

    /// Header, banners, chips and the wall, in one scroll; pinch steps through the tile sizes as Photos does.
    var scroller: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AnyView(header)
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
                    AnyView(sectionHeader)
                    PhotosWall(model: model, feed: photosFeed, selecting: selecting, selected: $selectedAssets,
                               columnCount: LabLayout.tilesPerRow(columnCount, width: windowWidth))
                } else if model.library.isEmpty {
                    // The chips stay while 系统相册 is on: without them an empty 全部 had no way back.
                    if source == "photos" { AnyView(sectionHeader) }
                    AnyView(emptyState)
                } else {
                    AnyView(sectionHeader)
                    // The wall runs nearly edge to edge (2 pt) so three tiles a row are as large as they can be.
                    AnyView(wall).padding(.horizontal, -12)
                }
            }
            .padding(EdgeInsets(top: 10, leading: 14, bottom: selecting ? 148 : 100, trailing: 14))
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .top) {
            // What scrolls under the status bar fades out rather than showing through.
            GeometryReader { g in
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: g.safeAreaInsets.top + 18)
                    .offset(y: -g.safeAreaInsets.top)
            }
            .allowsHitTesting(false)
        }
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
    }

    /// The selection's actions while selecting, else the camera button (unless the rail holds it).
    @ViewBuilder var bottomControls: some View {
        if selecting {
            Group { if showingSystemPhotos { AnyView(photosSelectionBar) } else { AnyView(selectionBar) } }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(2)
        } else if !sideRail {
            cameraButton
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 20))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
                .zIndex(2)
        }
    }

    func withSheets(_ content: some View) -> some View {
        content
            .sheet(isPresented: $showingSettings) { SettingsView(model: model) }
            .sheet(isPresented: $showingTrash) { TrashView(model: model) }
            .sheet(isPresented: $choosingPasteParts) { PasteGroupsSheet(model: model) }
            .sheet(isPresented: $exportSettingsOpen) { ExportSettingsSheet(model: model) }
            .sheet(isPresented: Binding(get: { infoFor != nil }, set: { if !$0 { infoFor = nil } })) {
                if let infoFor { InfoSheet(model: model, id: infoFor) }
            }
            .sheet(item: $doubling) { spec in
                DoubleSheet(model: model, spec: spec, replacing: doubleReplacing) { selected.removeAll() }
                    .onDisappear { doubleReplacing = nil }
            }
            .sheet(item: $pairing) { spec in
                PairSheet(model: model, spec: spec, replacing: pairReplacing) { selected.removeAll() }
                    .onDisappear { pairReplacing = nil }
            }
            .fullScreenCover(isPresented: $culling) { CullView(model: model) }
            .fullScreenCover(item: $viewing) { v in PhotoViewer(model: model, ids: v.ids, current: v.id) { _ in } }
            .fullScreenCover(item: $comparing) { c in PhotoCompare(model: model, ids: c.ids) }
            .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.image, .rawImage, .folder],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { await model.importFiles(from: urls) } }
            }
    }

    func withDialogs(_ content: some View) -> some View {
        content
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
        .confirmationDialog(String(localized: "删除这些照片？"),
                            isPresented: $showingDelete,
                            titleVisibility: .visible) {
            let inPhotos = model.photosAssets(of: deleteIDs)
            Button(String(localized: "只从底片删除 \(deleteIDs.count) 张"), role: .destructive) {
                model.trashPhotos(deleteIDs)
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
                 ? String(localized: "照片会移到底片的“最近删除”，\(ViewModel.trashKeepDays) 天内可以恢复，不影响系统相册。")
                 : String(localized: "这些照片在“照片”里还有原片或冲洗好的成片。“只从底片删除”不动“照片”，底片里的会移到“最近删除”；“保留原片”只删导出的成片；“同时删除”会把它们移到“最近删除”（iOS 会再确认一次，30 天内可恢复）。"))
        }
    }

    // MARK: - header

    var header: some View {
        VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "SPEKTRA CAM · 暗房"))
                    .font(.system(.caption2, design: .monospaced, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(Color.labRed.opacity(0.9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                Text(selecting ? String(localized: "选择照片") : String(localized: "底片"))
                    .font(.system(.largeTitle, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(Color.labCream)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if !sideRail {
                LabGlassGroup(spacing: 8) { HStack(spacing: 8) { headerButtons } }
            }
        }
        // The stats on a line of their own, the full width: beside four buttons they were cut short.
        Text(subtitle)
            .font(.system(.caption, design: .monospaced, weight: .medium))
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

    /// Select, import, light table, settings: in the header, or down the side rail.
    @ViewBuilder var headerButtons: some View {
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
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(Color.labCream)
                    .frame(width: 44, height: 44)
                    .labGlassInteractive(in: Circle())
            }
            .accessibilityLabel(String(localized: "导入照片"))
            headerButton("light.panel", String(localized: "观片台")) { model.lightTableRequested = true }
            headerButton("gearshape", String(localized: "设置")) { showingSettings = true }
        }
    }

    /// A wide side inset (the open iPhone Duo's status bar runs down the right edge): the header's buttons and the
    /// shutter move into that strip, a rail under the clock, instead of leaving it empty.
    var sideRail: Bool { trailingInset >= 50 }

    var railView: some View {
        VStack(spacing: 12) {
            // Gathered at the bottom, under the thumb: the strip's top holds the clock (taller on the outer screen).
            Spacer(minLength: 12)
            LabGlassGroup(spacing: 12) { VStack(spacing: 12) { headerButtons } }
            if !selecting {
                cameraButton
                    .scaleEffect(min(1, (trailingInset - 8) / 68))
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .padding(.bottom, 14)
        .frame(width: trailingInset)
        .frame(maxHeight: .infinity)
        .background(Color.labPanel.opacity(0.55))
    }

    /// The way to the camera: a shutter at the wall's bottom-right corner (no tab bar since 2026-11-17).
    var cameraButton: some View {
        Button { model.cameraRequested = true } label: {
            ZStack {
                Circle().strokeBorder(Color.labCream.opacity(0.9), lineWidth: 3)
                Circle().fill(Color.labRed).padding(7)
                Image(systemName: "camera.fill")
                    .font(.system(.title3, weight: .semibold))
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
                model.trashPhotos(ids)
                selected.subtract(ids)
                if model.library.isEmpty { selecting = false }
            }
        }
    }

    func headerButton(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(.system(.callout, weight: .semibold))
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
