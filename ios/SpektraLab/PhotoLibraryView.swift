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
    /// Slide selection under way: what was selected before it, and whether it adds to that or takes away.
    @State var sliding: (base: Set<UUID>, adding: Bool)?
    /// The pair / double exposure being set up, and the photo it remakes (编辑双拼), nil for a new one. One value: a
    /// sheet's content reads any other state as it was at the last redraw, so the first 编辑 made a second photo.
    struct Composing<Spec: Identifiable>: Identifiable { let spec: Spec; var replacing: UUID? = nil; var id: Spec.ID { spec.id } }
    @State var pairing: Composing<PairSpec>?
    @State var doubling: Composing<DoubleSpec>?
    /// 对比: two selected photos.
    struct Comparing: Identifiable { let ids: [UUID]; var id: String { ids.map(\.uuidString).joined() } }
    @State var comparing: Comparing?
    @State var showingPicker = false
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.labWindowSize) var windowSize
    @State var showingSettings = false
    @State var culling = false
    @State var showingTrash = false
    @State var choosingPasteParts = false
    /// Tiles a row, pinched on the wall (`level`).
    @AppStorage("SpektraLab.libraryColumns") var columnCount = 3
    /// The window's right safe inset: the open iPhone Duo's status bar strip (see `sideRail`).
    @State var trailingInset: CGFloat = 0
    /// "all", "imported", "captured", "favorite", "raw", "edited", "pair", "film:<id>", or "stars:<n>" (n or more; 0 none).
    @AppStorage("SpektraLab.libraryFilter") var filter = "all"
    /// The wall's order: "shot" (when taken), "added" (when it joined the library), "film" (by film name).
    @AppStorage("SpektraLab.librarySort") var sort = "added"
    @AppStorage("SpektraLab.librarySortOldestFirst") var oldestFirst = false
    /// "app": the wall is SpektraLab's own; "photos": the system library, read in place, is a view too.
    @AppStorage("SpektraLab.librarySource") var source = "app"
    var showingSystemPhotos: Bool { source == "photos" && filter == "photos" }
    @StateObject var photosFeed = PhotosFeed.shared
    /// System photos picked in the 系统相册 view, in the order tapped (a pair reads left to right).
    @State var selectedAssets: [String] = []
    @State var deleteIDs: Set<UUID> = []
    @State var showingDelete = false
    /// Where in the window the one photo to be deleted is.
    @State var deleteFrom = CGRect.zero
    /// The export button's question: these photos, in wall order, waiting for 导出 or 取消.
    @State var exportQuestion: [UUID]?
    @State var exportSettingsOpen = false
    /// Photos that came in since this filter was chosen, not looked at yet (`freshNote`).
    @State var fresh: Set<UUID> = []
    /// The photo the wall is asked to go to (`freshNote`).
    @State var going: (id: UUID, turn: Int)?
    /// 照片信息 open for this photo.
    @State var infoFor: UUID?
    /// The roll that is asked about before it is thrown away.
    @State var throwing: UUID?

    var selectablePhotoIDs: Set<UUID> {
        Set(model.library.lazy.filter { matches($0, filter) }.map(\.id))
    }

    // AnyView below on purpose: in a Debug build the whole nested view value of this page sat in one stack frame and
    // overflowed the phone's 1 MB main-thread stack at launch (2026-12-07; the simulator's larger stack hid it).
    var body: some View {
        withDialogs(withSheets(page))
            .animation(.labChoice, value: selecting)
            .animation(.labChoice, value: selected)
            .animation(.labChoice, value: model.libraryBusy)
            .sensoryFeedback(.selection, trigger: selected)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailingInset = $0 }
            .task(id: model.library.count) { await model.fillCaptureDates() }
            // What is acted on is what is seen selected: not photos gone meanwhile (deleted in Photos), nor another filter's.
            // Another filter, or a photo that no longer passes this one (a star, a recipe): nothing unseen stays selected.
            .onChange(of: selectablePhotoIDs) { _, now in selected.formIntersection(now) }
            .onChange(of: filter) { if filter != "all" { fresh = [] } }
            .onChange(of: [sort, "\(oldestFirst)"]) { fresh = [] }
            .onChange(of: model.library.map(\.id)) { old, now in fresh.formUnion(Set(now).subtracting(old)) }
            .onAppear { model.pruneDeletedAssets() }
#if DEBUG
            .onTour { if $0 == "wall:select" { selecting.toggle() } else if $0 == "wall:settings" { showingSettings.toggle() } }
#endif
            .onChange(of: scenePhase) { _, now in
                if now == .active { model.pruneDeletedAssets() }   // back from Photos, where one may have been deleted
            }
    }

    /// Black (as the camera: no tint under the status bar), the scrolling wall, and what floats over it.
    var page: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            AnyView(wall)
            AnyView(bottomControls)
            AnyView(freshNote)
            if let busy = model.libraryBusy {
                busyOverlay(busy).transition(.opacity).zIndex(4)
            }
        }
        .libraryNote(model, at: .bottom, inset: selecting ? 150 : 96)
        .overlay(alignment: .trailing) {
            // On a wide right inset (the folded Duo's status bar strip) the buttons stand in it as a rail.
            if sideRail {
                AnyView(railView)
                    .offset(x: trailingInset)
                    .ignoresSafeArea(edges: [.top, .bottom])
            }
        }
    }

    /// The photos, with all that stands above them.
    var wall: some View {
        (showingSystemPhotos ? albumWall : libraryWall)
            .ignoresSafeArea(edges: .vertical)
            .overlay(alignment: .top) {
                // What scrolls under the status bar fades out rather than showing through.
                GeometryReader { g in
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: g.safeAreaInsets.top + 18)
                        .offset(y: -g.safeAreaInsets.top)
                }
                .allowsHitTesting(false)
            }
            .overlay {
                GeometryReader { g in
                    let page = g.frame(in: .global)
                    askingDelete(Color.clear.frame(width: deleteFrom.width, height: deleteFrom.height), whileSelecting: false)
                        .offset(x: deleteFrom.minX - page.minX, y: deleteFrom.minY - page.minY)
                }
                .allowsHitTesting(false)
            }
            .task(id: showingSystemPhotos) {
                guard showingSystemPhotos else { return }
                photosFeed.onChange = { model.pruneDeletedAssets() }
                await photosFeed.load()
                model.pruneDeletedAssets()
            }
    }

    /// Header, banners and chips, and what is said where there are no photos: it scrolls with them.
    func top(_ photos: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            AnyView(header)
            if let recipe = model.clipboardRecipe {
                clipboardBanner(recipe)
            }
            if !selecting, let u = updates.available {
                updateBanner(u)
            }
            if !selecting, let r = model.capture.roll {
                rollBanner(r)
            }
            if !selecting {
                // One roll waiting has its card; more of them stand on their shelf.
                let waiting = model.capture.waiting
                ForEach(waiting.count > 1 ? model.capture.rolls.filter { $0.id == model.capture.atLab } : model.capture.rolls) { filmBanner($0) }
                if waiting.count > 1 { shelfBanner(waiting) }
                ClipCard(model: model)
            }
            if !selecting, let r = model.cullReminder {
                cullBanner(r)
            }
            if showingSystemPhotos {
                AnyView(sectionHeader)
                AnyView(albumNote)
            } else if model.library.isEmpty {
                // The chips stay while 系统相册 is on: without them an empty 全部 had no way back.
                if source == "photos" { AnyView(sectionHeader) }
                AnyView(emptyState)
            } else {
                AnyView(sectionHeader)
                if photos == 0 { empty(filterTitle) { withAnimation(.labChoice) { filter = "all" } } }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 14, bottom: photos > 0 ? 44 : 0, trailing: 14))       // the first section's name stands at its foot
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The selection's actions while selecting, else the camera button (unless the rail holds it).
    @ViewBuilder var bottomControls: some View {
        if selecting {
            Group { if showingSystemPhotos { AnyView(photosSelectionBar) } else { AnyView(selectionBar) } }
                .accessibilityElement(children: .contain)   // else a touch with VoiceOver finds the photo under a tile
                .accessibilitySortPriority(1)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(2)
        } else if !sideRail {
            cameraButton
                .accessibilityElement(children: .contain)   // else a touch with VoiceOver finds the photo under it
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 20))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
                .zIndex(2)
        }
    }

    func withSheets(_ content: some View) -> some View {
        content
            .photosPicker(isPresented: $showingPicker, selection: $pickerItems, maxSelectionCount: 100,
                          matching: .images, photoLibrary: .shared())
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                Task { @MainActor in
                    await model.importPickedItems(items)
                    pickerItems = []
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView(model: model) }
            .sheet(isPresented: $showingTrash) { TrashView(model: model) }
            .sheet(isPresented: Binding(get: { model.capture.clipsRequested }, set: { model.capture.clipsRequested = $0 })) { ClipsView(model: model) }
            .sheet(isPresented: $choosingPasteParts) { PasteGroupsSheet(model: model) }
            .sheet(isPresented: $exportSettingsOpen) { ExportSettingsSheet(model: model) }
            .sheet(isPresented: Binding(get: { infoFor != nil }, set: { if !$0 { infoFor = nil } })) {
                if let infoFor { InfoSheet(model: model, id: infoFor) }
            }
            .sheet(item: $doubling) { c in
                DoubleSheet(model: model, spec: c.spec, replacing: c.replacing) { leaveSelecting() }
            }
            .sheet(item: $pairing) { c in
                PairSheet(model: model, spec: c.spec, replacing: c.replacing) { leaveSelecting() }
            }
            .fullScreenCover(isPresented: $culling) { CullView(model: model) }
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
        .alert(String(localized: "这 \(model.reimportOffer?.count ?? 0) 张都导入过了"),
               isPresented: Binding(get: { model.reimportOffer != nil }, set: { if !$0 { model.reimportOffer = nil } }),
               presenting: model.reimportOffer) { offer in
            Button(String(localized: "再导入一次")) { Task { @MainActor in await model.importFiles(from: offer.urls, again: true) } }
            Button(String(localized: "取消"), role: .cancel) {}
        } message: { _ in
            Text(String(localized: "会作为新照片再加进底片，已有的不受影响。"))
        }
    }

    /// What the selection's 导出 asks, beside it.
    func askingExport(_ button: some View) -> some View {
        button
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
            let size = model.exportOptions.size.map { " · " + $0.title } ?? ""
            let format = String(localized: "格式：\(model.exportOptions.format.title) · \(model.exportOptions.colorSpace.title)\(quality)\(size)。")
            let old: String = before.count == 0 ? String(localized: "这几张都还没导出过。")
                : String(localized: "其中 \(before.count) 张已经导出过，“照片”里有它们的成片") + (before.changed > 0
                    ? String(localized: "；\(before.changed) 张在导出后又改过，新成片会和旧的不一样。")
                    : String(localized: "，导出后都没改过，新成片和旧的一样。")) + String(localized: "替换会把旧的移到“最近删除”。")
            let lost = model.library.count { ids.contains($0.id) && model.watermarkShelf.missing($0.recipe.watermarks) > 0 }
            let marks = lost > 0 ? "\n" + String(localized: "有 \(lost) 张的水印图片已经不在水印库里，成片上不会有。") : ""
            Text(String(localized: "每张按自己的配方冲洗，存到“照片”。") + old + "\n" + format + marks)
        }
    }

    /// 删除's question: beside the selection's button, or the photo whose menu it was.
    func askingDelete(_ content: some View, whileSelecting: Bool) -> some View {
        content.askingDelete(deleteIDs, model, isPresented: Binding(get: { showingDelete && selecting == whileSelecting }, set: { showingDelete = $0 })) {
            leaveSelecting()
        }
    }

    // MARK: - header

    var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selecting ? String(localized: "选择照片") : String(localized: "底片"))
                    .font(.system(.largeTitle, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(Color.labCream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(subtitle)
                    .font(.system(.caption, design: .monospaced, weight: .medium))
                    .foregroundStyle(Color.labDim)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 8)
            if !sideRail {
                LabGlassGroup(spacing: 8) { HStack(spacing: 8) { headerButtons } }
            }
        }
    }

    /// Select, import, and the other rooms by name (three icons of their own until 2027-01-01, and a drop told nobody
    /// it was the darkroom): in the header, or down the side rail.
    @ViewBuilder var headerButtons: some View {
        if !model.library.isEmpty {
            headerButton(selecting ? "xmark" : "checkmark.circle", selecting ? String(localized: "结束选择") : String(localized: "选择照片")) {
                withAnimation(.labChoice) {
                    selecting.toggle()
                    if !selecting { selected.removeAll(); selectedAssets.removeAll() }
                }
            }
            .id(selecting)      // two buttons, not one that moves: VoiceOver kept a frame over both places
        }
        if !selecting {
            Menu {
                Button { showingPicker = true } label: { Label(String(localized: "从“照片”选…"), systemImage: "photo.on.rectangle") }
                Button { showingFileImporter = true } label: { Label(String(localized: "从文件 / 存储卡导入…"), systemImage: "sdcard") }
            } label: {
                headerLabel("plus")
            }
            .accessibilityLabel(String(localized: "导入照片"))
            let rolls = model.capture.waiting.count
            Menu {
                if Older.hasFilmCamera {
                    Button { model.capture.shelfRequested = true } label: {
                        Label(String(localized: "暗房"), systemImage: rolls == 0 ? "drop" : "drop.fill")
                        Text(rolls == 0 ? String(localized: "冲胶卷、印照片") : String(localized: "架子上有 \(rolls) 卷胶卷"))
                    }
                }
                Button { model.lightTableRequested = true } label: {
                    Label(String(localized: "观片台"), systemImage: "light.panel")
                    Text(String(localized: "把照片摆在灯箱上看"))
                }
                Divider()
                Button { showingSettings = true } label: { Label(String(localized: "设置"), systemImage: "gearshape") }
            } label: {
                headerLabel("ellipsis")
                    .overlay(alignment: .topTrailing) {
                        // Rolls wait in the darkroom.
                        if rolls > 0 { Circle().fill(Color.labRed).frame(width: 10, height: 10).offset(x: -3, y: 3) }
                    }
            }
            .accessibilityLabel(String(localized: "更多"))
            .accessibilityValue(rolls == 0 ? "" : String(localized: "架子上有 \(rolls) 卷胶卷"))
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
        Button { model.shootRequested = .ask } label: {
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

    private func headerLabel(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(.callout, weight: .semibold))
            .foregroundStyle(Color.labCream)
            .frame(width: 44, height: 44)
            .labGlassInteractive(in: Circle())
    }

    private func headerButton(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { headerLabel(symbol) }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityRemoveTraits(.isSelected)      // a checkmark symbol brings it along
        .contentShape(.accessibility, Circle())      // the circle, not the glass group's whole row
    }

    var subtitle: String {
        let edited = model.library.filter(\.isEdited).count
        if model.library.isEmpty { return String(localized: "导入一组照片，统一调色") }
        if selecting {
            let (n, all) = showingSystemPhotos ? (selectedAssets.count, photosFeed.assets?.count ?? 0) : (selected.count, model.library.count)
            return n == 0 ? String(localized: "轻点照片进行多选") : String(localized: "已选 \(n) 张 · 共 \(all) 张")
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
