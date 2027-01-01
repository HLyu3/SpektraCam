//  SettingsView.swift — the app's settings: the camera and its roll, feedback, new photos, storage.

import Photos
import SwiftUI

struct SettingsView: View {
    var model: ViewModel
    @ObservedObject private var updates = UpdateCheck.shared
    @AppStorage(UpdateCheck.enabledKey) private var checkUpdates = true
    @AppStorage(Experimental.videoKey) private var video = Experimental.video
    @AppStorage(Experimental.filmsKey) private var moreFilms = Experimental.films
    @Environment(\.dismiss) private var dismiss
    @AppStorage("SpektraLab.cameraFormat") private var format = CameraController.Format.proRAW.rawValue
    @AppStorage("SpektraLab.cameraSizeMP") private var sizeMP = 12   // ProRAW 12 MP by default (48 MP files are ~75 MB and slow to develop)
    @AppStorage("SpektraLab.cameraLensLabel") private var lensLabel = "x"
    @AppStorage(ViewModel.reopenKey) private var reopenTo = UserDefaults.standard.bool(forKey: "SpektraLab.openToCamera") ? "camera" : "last"
    @AppStorage("SpektraLab.cameraToPhotos") private var toPhotos = false
    @AppStorage("SpektraLab.haptics") private var haptics = true
    @AppStorage(ViewModel.newPhotoLookKey) private var newPhotoLook =
        UserDefaults.standard.bool(forKey: ViewModel.newPhotoKey) ? "last" : ""
    @AppStorage(ImageDecoder.previewLongEdgeKey) private var previewLongEdge = 1920
    @AppStorage("SpektraLab.lensCorrection") private var lensCorrection = true
    @AppStorage("SpektraLab.librarySource") private var source = "app"
    @AppStorage("SpektraLab.libraryFilter") private var filter = "all"
    @State private var body_ = CameraBody.number
    @State private var nextFrame = CameraBody.nextFrame
    @AppStorage(CameraMode.key) private var cameraMode = ""
    @State private var storage = ""
    @State private var cacheBytes: Int64 = 0
    @State private var backupSize = "…"
    @State private var backingUp: String?
    @State private var pickingFolder = false
    @State private var backupFolder = LibraryBackup.folderTitle
    @ObservedObject private var backup = AutoBackup.shared
    @State private var pickingBackup = false
    @State private var restoreFrom: URL?
    /// A picked folder that already holds a backup of another library, and how many photos that has.
    @State private var strangers: (folder: URL, count: Int)?
    @State private var restoreReady = false
    @AppStorage(DevelopCache.keepDaysKey) private var cacheDays = 14
    @AppStorage(ViewModel.negativeKeepDaysKey) private var keepDays = 7
    @AppStorage(ViewModel.unexportedDeleteDaysKey) private var unexportedDays = 0
    @State private var confirmingCleanup = false
    @State private var cleanable: (count: Int, bytes: Int64) = (0, 0)

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var page: SettingsPage?

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                ForEach(SettingsPage.allCases) { p in
                    NavigationLink(value: p) { SettingsPageLabel(page: p) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.labInk.ignoresSafeArea())
            .navigationTitle(String(localized: "设置"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(String(localized: "完成")) { dismiss() }.fontWeight(.semibold) }
            }
        } detail: {
            Group {
                switch page {
                case .recipes: RecipesView(model: model)
                case .camera: form { cameraPage }
                case .develop: form { developPage }
                case .library: form { libraryPage }
                case .backup: form { backupPage }
                case .general: form { generalPage }
                case nil: Color.labInk.ignoresSafeArea()
                }
            }
            .navigationTitle(page?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
        }
        // Side by side on a wide window (iPad, the Duo open): the first page is open already.
        .onAppear { if sizeClass == .regular, page == nil { page = .camera } }
        .task { refreshStorage() }
        .tint(Color.labRed)
        .preferredColorScheme(.dark)
        .labSheetBackground()
        .pageSized()
        .libraryNote(model)
    }

    private func form<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        Form { content() }
            .scrollContentBackground(.hidden)
            .background(Color.labInk.ignoresSafeArea())
    }

    @ViewBuilder private var cameraPage: some View {
        Section {
            LabeledContent(String(localized: "机身")) {
                HStack(spacing: 10) {
                    Text(String(localized: "\(body_) 号")).monospacedDigit()
                    Button(String(localized: "换一台")) { CameraBody.changeBody(); body_ = CameraBody.number }
                        .buttonStyle(.bordered)
                }
            }
            LabeledContent(String(localized: "过片")) {
                HStack(spacing: 10) {
                    Text(String(localized: "下一张第 \(nextFrame) 格")).monospacedDigit()
                    Button(String(localized: "换一格")) { CameraBody.advance(); nextFrame = CameraBody.nextFrame }
                        .buttonStyle(.bordered)
                }
            }
        } header: {
            Text(String(localized: "机身与过片"))
        } footer: {
            Text(String(localized: "片边上的帧号和机身细节从这里来。每张新照片占一格，1–36 循环。"))
        }
        Section {
            Picker(String(localized: "拍摄"), selection: Binding(get: { "\(format)-\(sizeMP == 0 ? 48 : sizeMP)" },
                                                set: { id in
                                                    if let m = CaptureMode.all.first(where: { $0.id == id }) {
                                                        format = m.format.rawValue; sizeMP = m.megapixels
                                                    }
                                                })) {
                ForEach(CaptureMode.all) { m in
                    VStack(alignment: .leading) {
                        Text(m.title)
                        Text(m.detail).font(.caption).foregroundStyle(Color.labDim)
                    }
                    .tag(m.id)
                }
            }
            .pickerStyle(.navigationLink)
            if Older.hasFilmCamera {
                Picker(String(localized: "点拍照时"), selection: $cameraMode) {
                    Text(String(localized: "每次都问")).tag(CameraMode.ask.rawValue)
                    Text(String(localized: "普通相机")).tag(CameraMode.phone.rawValue)
                    Text(String(localized: "胶片相机")).tag(CameraMode.film.rawValue)
                }
            }
            Picker(String(localized: "镜头显示"), selection: $lensLabel) {
                Text(String(localized: "倍率")).tag("x")
                Text(String(localized: "焦段")).tag("mm")
            }
            PlaceRow()
        } header: {
            Text(String(localized: "拍摄"))
        } footer: {
            Text(String(localized: "有的镜头没有选中的尺寸，就用它最大的。拍完在后台自动冲洗；“无胶卷”不冲洗，原片直接存进“照片”。"))
        }
        Section {
            Picker(String(localized: "重新打开时"), selection: $reopenTo) {
                Text(String(localized: "回到上次的位置")).tag("last")
                Text(String(localized: "回到照片库")).tag("library")
                Text(String(localized: "总是打开相机")).tag("camera")
            }
        } header: {
            Text(String(localized: "打开 App"))
        } footer: {
            Text(String(localized: "离开 2 分钟以内回来，还在原来的地方。"))
        }
        Section {
            Toggle(String(localized: "拍摄的照片也存入“照片”"), isOn: $toPhotos)
            Picker(String(localized: "已导出的原片"), selection: $keepDays) {
                ForEach([1, 3, 7, 14, 30, 60, 90], id: \.self) { Text(String(localized: "\($0) 天后清理")).tag($0) }
                Text(String(localized: "一直保留")).tag(0)
            }
            Picker(String(localized: "没导出的照片"), selection: $unexportedDays) {
                Text(String(localized: "一直保留")).tag(0)
                ForEach([7, 14, 30, 60, 90, 180, 365], id: \.self) { Text(String(localized: "\($0) 天后清理")).tag($0) }
            }
        } header: {
            Text(String(localized: "底片"))
        } footer: {
            Text(String(localized: "用这个 App 拍的原片，到期先移到“最近删除”，\(ViewModel.trashKeepDays) 天后才真正删掉。“照片”里的成片不受影响。"))
        }
    }

    @ViewBuilder private var developPage: some View {
        Section {
            NavigationLink {
                NewPhotoLookPage(model: model, choice: $newPhotoLook)
            } label: {
                LabeledContent(String(localized: "新照片"), value: NewPhotoLookPage.title(newPhotoLook, model: model))
            }
        } header: {
            Text(String(localized: "新照片"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "新导入的照片一开始的样子。用相机拍的，按装好的胶卷来。"))
                Text(String(localized: "选胶片时会自动配上推荐的相纸。在拍照页换了另一张推荐相纸，以后这卷就用它。"))
            }
        }
        Section {
            Picker(String(localized: "预览尺寸"), selection: $previewLongEdge) {
                ForEach(ImageDecoder.previewLongEdgeChoices, id: \.self) { Text("\($0) px").tag($0) }
            }
        } header: {
            Text(String(localized: "预览"))
        } footer: {
            Text(String(localized: "编辑时的画面大小：越大越清楚，拖动越慢，下次打开照片时生效。导出始终是全尺寸。"))
        }
        Section {
            Toggle(String(localized: "镜头校正"), isOn: $lensCorrection)
                .onChange(of: lensCorrection) { DevelopCache.prune(in: model.libraryRootURL, olderThanDays: nil) }     // decoded the other way
        } footer: {
            Text(String(localized: "只对 RAW：按相机记在照片里的数据校正畸变和暗角。"))
        }
    }

    @ViewBuilder private var libraryPage: some View {
        Section {
            Picker(String(localized: "来源"), selection: $source) {
                Text(String(localized: "Spektra Cam 图库")).tag("app")
                Text(String(localized: "系统相册")).tag("photos")
            }
            .onChange(of: source) { _, new in filter = new == "photos" ? "photos" : "all" }
            PhotoAccessRow()
        } header: {
            Text(String(localized: "来源"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "从“照片”添加的只是链接，原图留在那里，不占两份空间。"))
                Text(String(localized: "选“系统相册”，底片页会多出一栏，可以直接冲洗那里的照片。"))
            }
        }
        Section {
            LabeledContent(String(localized: "总共占用"), value: storage)
            // 冲洗缓存: what makes viewing and editing fast; it can always be made again.
            LabeledContent(String(localized: "冲洗缓存"), value: ExportSheet.format(bytes: cacheBytes))
            Picker(String(localized: "缓存保留"), selection: $cacheDays) {
                ForEach([3, 7, 14, 30, 90], id: \.self) { Text(String(localized: "\($0) 天没看就删")).tag($0) }
                Text(String(localized: "一直保留")).tag(0)
            }
            Button(String(localized: "清除冲洗缓存")) {
                DevelopCache.prune(in: model.libraryRootURL, olderThanDays: nil)
                refreshStorage()
            }
            .disabled(cacheBytes == 0)
        } header: {
            Text(String(localized: "存储空间"))
        } footer: {
            Text(String(localized: "缓存让查看和编辑马上打开，每张约 30–50 MB。删掉不会丢照片，用到时会重新冲洗。"))
        }
        Section {
            Button(cleanable.count == 0 ? String(localized: "没有可清理的底片")
                   : String(format: String(localized: "清理已导出的底片 · %d 张 · %@"), cleanable.count, ExportSheet.format(bytes: cleanable.bytes))) {
                confirmingCleanup = true
            }
            .disabled(cleanable.count == 0)
            .confirmationDialog(String(localized: "删除 \(cleanable.count) 张底片？"), isPresented: $confirmingCleanup, titleVisibility: .visible) {
                Button(String(localized: "删除底片"), role: .destructive) {
                    model.deletePhotos(Set(model.expendableNegatives(olderThanDays: nil).map(\.id)))
                    refreshStorage()
                }
            } message: {
                Text(String(localized: "这些是用 Spektra Cam 相机拍的原片，成片已经导出到“照片”。删除后不能再重新冲洗，成片不受影响。"))
            }
        }
    }

    /// What a picked folder with another library's backup in it asks, beside the button.
    private func askingStrangers(_ button: some View) -> some View {
        button
        .confirmationDialog(String(localized: "这个文件夹里已经有一份备份（\(strangers?.count ?? 0) 张照片）"),
                            isPresented: Binding(get: { strangers != nil }, set: { if !$0 { strangers = nil } }), titleVisibility: .visible) {
            Button(String(localized: "恢复这份备份")) {
                if let url = strangers?.folder { Task { await restore(url, thenBackUpThere: true) } }
            }
            Button(String(localized: "删掉它，备份现在的底片库"), role: .destructive) {
                if let url = strangers?.folder { backUp(to: url, replacing: true) }
            }
        } message: {
            Text(String(localized: "它不是现在这个底片库的，多半是重装 App 之前留下的。想找回那些照片和配方，先恢复它：现在的底片库会被它替换掉，之后继续自动备份到这里。"))
        }
    }

    @ViewBuilder private var backupPage: some View {
        // 自动备份 / 从备份恢复 (`Model/LibraryBackup.swift`).
        Section {
            if let folder = backupFolder {
                LabeledContent(String(localized: "备份到"), value: folder)
                LabeledContent(String(localized: "上次备份")) {
                    if backup.running { HStack(spacing: 6) { ProgressView().controlSize(.small); Text(String(localized: "正在备份…")) } }
                    else { Text(LibraryBackup.last?.formatted(.relative(presentation: .named)) ?? String(localized: "还没备份过")) }
                }
                if let error = backup.lastError {
                    Text(String(localized: "上次失败：\(error)")).font(.caption).foregroundStyle(Color.labRed)
                }
                Button(String(localized: "立即备份")) { backup.run(force: true) }.disabled(backup.running)
                askingStrangers(Button(String(localized: "换一个文件夹…")) { pickingFolder = true })
                Button(String(localized: "关闭自动备份"), role: .destructive) { LibraryBackup.forgetFolder(); backupFolder = nil }
            } else {
                askingStrangers(Button(String(localized: "开启自动备份…")) { pickingFolder = true })
            }
            LabeledContent(String(localized: "底片库大小"), value: backupSize)
            Button(String(localized: "从备份恢复…")) { pickingBackup = true }
                .disabled(backingUp != nil || backup.running)
                .confirmationDialog(String(localized: "用这个备份替换现在的底片库？"), isPresented: Binding(get: { restoreFrom != nil }, set: { if !$0 { restoreFrom = nil } }),
                                    titleVisibility: .visible) {
                    Button(String(localized: "恢复"), role: .destructive) {
                        if let url = restoreFrom { Task { await restore(url) } }
                    }
                } message: {
                    Text(String(localized: "选的是备份文件夹（“Spektra Cam Library”或它所在的文件夹）。现在的底片库会被备份里的替换掉，设置也会恢复成备份时的样子。恢复会在重新打开 App 时完成。"))
                }
            if let backingUp { Text(backingUp).font(.caption).foregroundStyle(Color.labDim) }
        } header: {
            Text(String(localized: "备份"))
        } footer: {
            Text(String(localized: "每次离开 App，把新增和改过的内容同步到你选的文件夹（推荐 iCloud 云盘），换手机也能用。用免费 Apple ID 安装时，App 过期或重装会丢掉底片库，可以从这里恢复。从“照片”添加的只备份链接。"))
        }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            Task {
                do {
                    let count = try await Task.detached { try LibraryBackup.strangers(in: url) }.value
                    if count > 0 { strangers = (url, count) } else { backUp(to: url) }
                } catch { model.libraryMessage = String(localized: "备份失败：\(error.localizedDescription)") }
            }
        }
        .background {
            // A second importer on the same view is ignored by SwiftUI: the restore's lives on its own view.
            Color.clear.fileImporter(isPresented: $pickingBackup, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { restoreFrom = url }
            }
        }
        .alert(String(localized: "恢复准备好了"), isPresented: $restoreReady) {
            Button(String(localized: "现在重新打开")) { exit(0) }
        } message: {
            Text(String(localized: "App 会关闭，再次打开时换成备份里的底片库。"))
        }

    }

    @ViewBuilder private var generalPage: some View {
        Section(String(localized: "反馈")) {
            Toggle(String(localized: "触感反馈"), isOn: $haptics)
        }
        Section {
            Toggle(String(localized: "视频"), isOn: $video)
        } header: {
            Text(String(localized: "实验性功能"))
        } footer: {
            Text(String(localized: "相机里多出「照片 · 视频」切换。装着胶卷录像，可以拍完再冲（有颗粒和光晕），也可以边录边套颜色。第一次会要麦克风权限。"))
        }
        Section {
            Toggle(String(localized: "更多胶片"), isOn: $moreFilms)
        } footer: {
            Text(String(localized: "再多 80 款，很多彼此很像，颜色还没有逐款核对过。"))
        }
        Section(String(localized: "关于")) {
            LabeledContent("Spektra Cam",
                           value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
            Toggle(String(localized: "自动检查更新"), isOn: $checkUpdates)
            Button { updates.check(force: true) } label: {
                HStack {
                    Text(String(localized: "检查更新"))
                    Spacer()
                    if updates.checking { ProgressView() } else if let s = updates.status {
                        Text(s).foregroundStyle(Color.labDim)
                    }
                }
            }
            if updates.available != nil { UpdateButtons(updates: updates) }
            Text(String(localized: "基于 SpektraLab 引擎（JamesQiu2005/SpektraLab），GPL-3。胶片和相纸特性文件来自 Andrea Volpato 的 spektrafilm（CC BY-SA 4.0）。"))
                .font(.footnote)
                .foregroundStyle(Color.labDim)
        }
    }

    private func refreshStorage() {
        let negatives = model.expendableNegatives(olderThanDays: nil)
        cleanable = (negatives.count, model.negativeBytes(negatives))
        let root = model.libraryRootURL, videos = model.clipBytes
        Task {
            let (kept, cache) = await Task.detached { (LibraryBackup.size(), DevelopCache.bytes(in: root)) }.value
            cacheBytes = cache
            storage = String(format: String(localized: "%@ · %d 张"), ExportSheet.format(bytes: kept + cache + videos), model.library.count)
            backupSize = ExportSheet.format(bytes: kept)
        }
    }

    /// Turns the automatic backup on, into `folder`.
    private func backUp(to folder: URL, replacing: Bool = false) {
        do {
            if replacing { try LibraryBackup.removeBackup(in: folder) }
            try LibraryBackup.setFolder(folder)
            backupFolder = LibraryBackup.folderTitle
            backup.run(force: true)
        } catch {
            model.libraryMessage = String(localized: "备份失败：\(error.localizedDescription)")
        }
    }

    private func restore(_ url: URL, thenBackUpThere: Bool = false) async {
        restoreFrom = nil
        backingUp = String(localized: "正在读取备份…")
        do {
            try await Task.detached(priority: .userInitiated) {
                try LibraryBackup.prepareRestore(from: url) { done, all in
                    Task { @MainActor in if backingUp != nil { backingUp = String(localized: "正在读取备份 \(done)/\(all)…") } }
                }
            }.value
            if thenBackUpThere { try? LibraryBackup.setFolder(url); backupFolder = LibraryBackup.folderTitle }
            backingUp = nil
            restoreReady = true
        } catch {
            backingUp = nil
            model.libraryMessage = String(localized: "恢复失败：\(error.localizedDescription)")
        }
    }
}

/// 拍摄地点: turning it on asks for the permission there and then, not over the viewfinder.
struct PlaceRow: View {
    @AppStorage(ShotPlace.key) private var on = false
    @State private var refused = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Toggle(isOn: $on) {
            Text(String(localized: "记录拍摄地点"))
            Text(String(localized: "写进照片文件里，只在相机打开时定位"))
        }
        .task(id: on) { await check() }
        // Back from Settings, where it may have been allowed or taken away. Not one task for both: iOS's question makes the app
        // inactive, and a task ended by that would take the question off the screen.
        .onChange(of: phase) { _, p in if p == .active { Task { await check() } } }
        if on && refused {
            Button(String(localized: "没有定位权限，到系统设置里打开")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        }
    }

    private func check() async {
        refused = on ? await !ShotPlace.ask() : false
        ShotPlace.refresh()
    }
}

/// 相册权限: what the app may read, and where to change it. Limited access ("选择照片") can add photos with the
/// system picker; anything else is changed in iOS Settings, which this opens (the app cannot ask twice).
struct PhotoAccessRow: View {
    @State private var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Environment(\.scenePhase) private var phase

    private var label: String {
        switch status {
        case .authorized: String(localized: "完全访问")
        case .limited: String(localized: "部分照片")
        case .denied, .restricted: String(localized: "不允许")
        default: String(localized: "未设置")
        }
    }

    var body: some View {
        LabeledContent(String(localized: "相册权限"), value: label)
            // Back from Settings: read it again.
            .onChange(of: phase) { _, p in
                if p == .active { status = PHPhotoLibrary.authorizationStatus(for: .readWrite) }
            }
        if status == .limited {
            Button(String(localized: "选择更多可访问的照片…")) {
                if let top = ShareController.top { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) }
            }
        }
        if status == .notDetermined {
            Button(String(localized: "允许访问相册")) {
                Task { @MainActor in status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
            }
        } else if status != .authorized {
            Button(String(localized: "到系统设置改为“完全访问”")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        }
    }
}

/// 新照片: what a new import starts with — 无胶片, the last look, a saved recipe, or a film on a paper.
struct NewPhotoLookPage: View {
    var model: ViewModel
    @Binding var choice: String

    static func title(_ choice: String, model: ViewModel) -> String {
        if choice.isEmpty { return String(localized: "无胶片") }
        if choice == "last" { return String(localized: "上次使用") }
        if choice.hasPrefix("recipe:") {
            return model.savedRecipes.first { $0.roll == choice }?.name ?? String(localized: "无胶片")
        }
        let parts = choice.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        return model.shortFilmName(for: parts[0])
    }

    private var film: String? {
        guard !choice.isEmpty, choice != "last", !choice.hasPrefix("recipe:") else { return nil }
        return choice.split(separator: "|", omittingEmptySubsequences: false).first.map(String.init)
    }
    private var paper: String {
        let parts = choice.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        return parts.count > 1 ? parts[1] : ""
    }

    var body: some View {
        Form {
            Section {
                row(String(localized: "无胶片"), detail: String(localized: "原图，自己再选胶片"), on: choice.isEmpty) { choice = "" }
                row(String(localized: "上次使用"), detail: String(localized: "最近一次在编辑页调好的配方"), on: choice == "last") { choice = "last" }
            }
            if let film {
                Section {
                    Picker(String(localized: "相纸"), selection: Binding(get: { paper }, set: { choice = "\(film)|\($0)" })) {
                        Text(String(localized: "推荐（\(model.shortFilmName(for: model.paper(for: film)))）")).tag("")
                        ForEach(model.papers.filter { model.catalog.canPrint(film: film, on: $0.id) }) { p in
                            Text(p.name).tag(p.id)
                        }
                    }
                } header: {
                    Text(String(localized: "\(model.filmName(for: film)) 印在"))
                } footer: {
                    if model.catalog.isSlide(film) { Text(String(localized: "反转片直接扫描，不用相纸。")) }
                }
            }
            if !model.savedRecipes.isEmpty {
                Section(String(localized: "我的配方")) {
                    ForEach(model.savedRecipes) { r in
                        row(r.name, detail: model.filmName(for: r.recipe.filmID), on: choice == r.roll) { choice = r.roll }
                    }
                }
            }
            // The pickers' own grouping (by kind, or by maker as Settings chooses): `films` is already in that order.
            ForEach(Array(Stock.grouped(model.films).enumerated()), id: \.offset) { _, group in
                let (title, stocks) = group
                Section(title) {
                    ForEach(stocks) { s in
                        row(s.name, detail: nil, on: film == s.id) { choice = "\(s.id)|" }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.labInk.ignoresSafeArea())
        .navigationTitle(String(localized: "新照片"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, detail: String?, on: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.labCream)
                    if let detail { Text(detail).font(.caption).foregroundStyle(Color.labCream.opacity(0.5)) }
                }
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(Color.labRed) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The settings' pages, listed as iOS Settings lists them: an icon on a coloured tile, then the title.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable {
    case recipes, camera, develop, library, backup, general
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recipes: String(localized: "配方与胶片")
        case .camera: String(localized: "相机")
        case .develop: String(localized: "冲洗")
        case .library: String(localized: "照片库")
        case .backup: String(localized: "备份")
        case .general: String(localized: "通用")
        }
    }
    var symbol: String {
        switch self {
        case .recipes: "wand.and.stars"
        case .camera: "camera.fill"
        case .develop: "film"
        case .library: "photo.on.rectangle"
        case .backup: "externaldrive.fill.badge.icloud"
        case .general: "gearshape.fill"
        }
    }
    var tint: Color {
        switch self {
        case .recipes: Color.labRed
        case .camera: .gray
        case .develop: .orange
        case .library: .blue
        case .backup: .teal
        case .general: .gray
        }
    }
}

struct SettingsPageLabel: View {
    let page: SettingsPage
    var body: some View {
        Label {
            Text(page.title)
        } icon: {
            Image(systemName: page.symbol)
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(page.tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}
