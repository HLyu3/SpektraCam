//  ContentView.swift — the editor page (`EditorView`): top bar, the picture, the deck of tools, and what lies over
//  them while exporting. The picture is in EditorPicture, the deck in Edit/EditorDeck, the debug hooks in
//  DebugHooks.swift. (The file keeps its old name; the app's root view is in PhotoLibraryView.swift.)

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

struct EditorView: View {
    @Environment(ViewModel.self) var model
    @Environment(\.labWindowSize) var windowSize
    @State var showingExport = false
    @State var showingDiagnostics = false
    @State var stage: EditStage = .film
    @State var chosenTool: [EditStage: String] = [:]
    /// The 水印 tool is open (finish stage): its marks can be moved on the picture.
    var editingMarks: Bool {
        stage == .finish && chosenTool[.finish] == "watermark"
    }
    /// The 局部 tool is open: its layer's handles are on the picture.
    var editingLocal: Bool {
        stage == .finish && chosenTool[.finish] == "local" && model.editor.hasLocals
    }
    /// A tool's handles are on the picture: its own taps and hold stand down.
    var handlesOnPicture: Bool { editingMarks || editingLocal }
    @State var immersive = false
    @State var zoom: CGFloat = 1
    @State var pan = CGSize.zero
    @State var fingers = PictureFingers()
    /// How far a pinch can go (`ViewModel.mostZoom`), worked out as it begins.
    @State var most: CGFloat = 4
    @Environment(\.displayScale) var displayScale
    @State var cropImage: CropImage?
    /// The crop page's picture is being read: a RAW only LibRaw opens takes ~2 s.
    @State var openingCrop = false
    @State var browsingPapers: Bool?
    @State var savingRecipe = false
    @State var showingHistory = false
    @AppStorage(ViewModel.histogramKey) var showHistogram = false
    @State var recipeName = ""

    var body: some View {
        ZStack(alignment: .bottom) {
            LabBackdrop()
            page
            if !immersive, let why = failureMessage { notice(why).floatsOverPicture() }
            if immersive { leaveFullScreen }
            if model.exporting { exportingCover.floatsOverPicture() }
            if let note = model.exportNotice { exportNote(note) }
        }
        .libraryNote(model)
        .animation(.labRoom, value: immersive)
        .onChange(of: immersive) { model.setShowingOriginal(false) }       // its button goes with the rest
        .statusBarHidden(immersive)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)   // the editor's deck is a fixed-height tool strip
        .sheet(isPresented: $showingDiagnostics) { diagnosticsSheet }
        .sheet(isPresented: $showingHistory) {
            if let id = model.editingPhotoID { EditHistorySheet(model: model, photoID: id) }
        }
        .alert(String(localized: "存为配方"), isPresented: $savingRecipe) {
            TextField(String(localized: "名字"), text: $recipeName)
            Button(String(localized: "取消"), role: .cancel) {}
            Button(String(localized: "存")) { model.saveCurrentRecipe(named: recipeName) }
        } message: {
            Text(String(localized: "胶片、相纸、曝光、效果、片边、日期和后期都会存进去；裁剪和修复不会。"))
        }
        .sheet(item: Binding(get: { browsingPapers.map(BrowseStocks.init) }, set: { browsingPapers = $0?.papers })) {
            StockBrowser(model: model, papers: $0.papers).labSheetBackground()
        }
        .fullScreenCover(item: $cropImage) { item in
            CropScreen(image: item.image,
                       onDone: { model.setCrop($0); cropImage = nil },
                       onCancel: { cropImage = nil },
                       crop: model.crop)
        }
#if DEBUG
        .task { await runTestHooks() }
        .onTour { what in
            let part = what.split(separator: ":").map(String.init)
            switch (part[0], part[1]) {
            case ("stage", let s): if let to = [EditStage.frame, .lens, .develop, .film, .paper, .finish].first(where: { "\($0)" == s }) { withAnimation(.labChoice) { stage = to } }
            case ("tool", _): chosenTool[.finish] = part[2]
            case ("editor", "slide"): Task { for i in 0..<60 { model.edit { $0.params[FilmParam.exposureCompensation.key] = Double(i < 30 ? i : 60 - i) / 30 }; try? await Task.sleep(for: .milliseconds(12)) } }
            case ("editor", "film"): model.edit { $0.filmStock = $0.filmStock == "kodak_gold_200" ? "kodak_portra_400" : "kodak_gold_200" }
            case ("editor", "full"): withAnimation(.labRoom) { immersive.toggle() }
            case ("editor", "export"): showingExport.toggle()
            case ("editor", "crop"):
                if cropImage != nil { cropImage = nil } else { Task { if let image = await model.cropSourceImage() { cropImage = CropImage(image: image) } } }
            case ("editor", "close"): close()
            default: break
            }
        }
#endif
    }

    /// The top bar, then the picture with the deck under it — or beside it on a wide window held sideways (the Duo
    /// open, an iPad), at the phone's width.
    var page: some View {
        let wide = LabLayout.toolsBeside(windowSize)
        let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return VStack(spacing: 0) {
            if !immersive {
                topBar
                    .disabled(model.exporting)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            layout {
                picture
                    // Every photo opens whole: the last one's zoom is not kept (the owner, 2026-11-17).
                    .onChange(of: model.editingPhotoID) { _, _ in showWhole() }
                    .onAppear { showWhole() }
                    .onChange(of: editingMarks) { _, on in if on { withAnimation(.labChoice) { showWhole() } } }
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                        model.dropDetail()
                    }
                if !immersive {
                    EditorDeck(model: model,
                               context: EditContext(
                                openCrop: {
                                    guard !openingCrop else { return }
                                    openingCrop = true
                                    Task {
                                        if let image = await model.cropSourceImage(), cropImage == nil { cropImage = CropImage(image: image) }
                                        openingCrop = false
                                    }
                                },
                                goTo: { s, tool in withAnimation(.labChoice) { stage = s; chosenTool[s] = tool } },
                                browseStocks: { browsingPapers = $0 }),
                               stage: $stage, chosen: $chosenTool, sidebar: wide)
                        .disabled(model.exporting)
                        .opacity(model.exporting ? 0.45 : 1)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .frame(width: wide ? LabLayout.columnWidth : nil)
                }
            }
        }
    }

    /// Full screen's only control, bottom right where undo sits otherwise.
    var leaveFullScreen: some View {
        Button { withAnimation(.labRoom) { immersive = false } } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(.subheadline, weight: .semibold))
                .frame(width: 40, height: 40)
                .labGlassInteractive(in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .floatsOverPicture()
        .foregroundStyle(Color.labCream)
        .accessibilityLabel(String(localized: "退出全屏"))
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 24, trailing: 18))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .transition(.opacity)
    }

    /// While an export runs it holds the engine: this covers the page so nothing can start a render.
    var exportingCover: some View {
            ZStack {
                Color.black.opacity(0.62)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .onLongPressGesture(minimumDuration: 0) {}
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(Color.labCream)
                    Text(String(localized: "正在导出"))
                        .font(.headline)
                        .foregroundStyle(Color.labCream)
                    Text(model.statusText)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Color.labDim)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    Text(String(localized: "完成前请不要切换 App"))
                        .font(.caption2)
                        .foregroundStyle(Color.labDim)
                }
                .padding(24)
                .frame(maxWidth: 280)
                .labGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .transition(.opacity)
            .zIndex(10)
            .accessibilityAddTraits(.isModal)
    }

    /// How the export went, for a few seconds at the top.
    func exportNote(_ notice: ViewModel.ExportNotice) -> some View {
            Label(notice.text, systemImage: notice.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(notice.ok ? Color.labCream : Color(red: 1, green: 0.6, blue: 0.5))
                .lineLimit(2)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(Color.labInk.opacity(0.85), in: Capsule())
                .labGlass(in: Capsule())
                .padding(.horizontal, 24)
                .padding(.top, 64)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(11)
                .task(id: notice.id) {
                    try? await Task.sleep(for: .seconds(notice.ok ? 2.5 : 5))
                    withAnimation(.labChoice) { if model.exportNotice?.id == notice.id { model.exportNotice = nil } }
                }
                .sensoryFeedback(notice.ok ? .success : .error, trigger: notice.id)
                .accessibilityAddTraits(.isStaticText)
    }

    // MARK: - top bar

    /// Back to the wall, where the picture goes into its tile.
    private func close() {
        guard let id = model.editingPhotoID else { return }
        let closed = ClosedPhoto(id, canvas: model.renderer?.view, picture: zoom <= 1.01 && !model.showingOriginal ? model.editor.pictureSize : nil)
        closed.changed = model.closeEditor()
        model.editor.closed = closed
    }

    /// Back, the film and paper (to the 胶片 stage), and the whole-photo actions: undo, redo,
    /// export, more. Tools live in the deck, never here.
    var topBar: some View {
        HStack(spacing: 6) {
            Button { close() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(.subheadline, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .labGlassInteractive(in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "返回照片墙"))

            Button {
                withAnimation(.labChoice) { stage = .film; chosenTool[.film] = "film" }
            } label: {
                LookCapsuleText(model: model)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .labGlassInteractive(in: Capsule())

            UndoButtons(model: model)
            .labGlassInteractive(in: Capsule())

            Button { model.setEdgeAside(false); showingExport = true } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(.subheadline, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .labGlassInteractive(in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.editor.pictureSize == nil)
            .opacity(model.editor.pictureSize == nil ? 0.4 : 1)
            .accessibilityLabel(String(localized: "导出"))
            .anchoredPanel(isPresented: $showingExport, anchored: LabLayout.isWide(windowSize.width)) { ExportSheet(model: model) }

            Menu {
                Section(String(localized: "配方")) {
                if let id = model.editingPhotoID {
                    Button { model.copyRecipe(from: id) } label: {
                        Label(String(localized: "复制这张照片的配方"), systemImage: "doc.on.doc")
                    }
                    if let copied = model.clipboardRecipe, model.recipeSourcePhotoID != id {
                        Button { model.pasteRecipeHere() } label: {
                            Label(String(localized: "粘贴配方 · \(model.filmName(for: copied.filmID))"), systemImage: "doc.on.clipboard")
                        }
                    }
                }
                Button { recipeName = model.currentLookName; savingRecipe = true } label: {
                    Label(String(localized: "存为配方…"), systemImage: "wand.and.stars")
                }
                }
                Section {
                Button { showingHistory = true } label: {
                    Label(String(localized: "编辑历史"), systemImage: "clock.arrow.circlepath")
                }
                // The history's first step; the later ones stay there, and undo brings them back.
                Button { model.goBack(to: 0) } label: {
                    Label(String(localized: "全部还原"), systemImage: "arrow.counterclockwise")
                    Text(String(localized: "回到第一次打开时的样子"))
                }
                Toggle(isOn: Binding(get: { showHistogram }, set: { showHistogram = $0; model.refreshHistogram() })) {
                    Label(String(localized: "直方图"), systemImage: "chart.bar.xaxis")
                }
                }
                Button { showingDiagnostics = true } label: {
                    Label(String(localized: "诊断信息"), systemImage: "info.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(.subheadline, weight: .semibold))
                    .frame(width: 32, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "更多"))
        }
        .tint(Color.labRed)
        .foregroundStyle(Color.labCream)
        .padding(.top, 3)
        .padding(.horizontal, 10)
    }
}
