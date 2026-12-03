//  ContentView.swift — the engine's picture, chosen from a scrolling strip.
//
//  This is the real SpektraLab pipeline: the frame goes to `spk_open`, the
//  enlarger is solved, and the print is rendered by the C++/Metal engine into
//  a texture that MetalCanvas draws with the engine's output transform.
//  Every film and paper here is a measured profile from
//  `<resources>/profiles`, and every slider is an engine parameter.
//
//  What changed is only how those choices are reached. The two list sheets
//  are gone; films, papers and the parameter controls now live in a bottom
//  deck with a horizontal strip, so the picture stays on screen while a
//  person swipes through them.

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

struct EditorView: View {
    @Environment(ViewModel.self) var model
    @State var showingExport = false
    @State var showingDiagnostics = false
    @State var hiddenError: String?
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
    /// A tool's handles take the fingers on the picture: its own zoom and hold stand down.
    var handlesOnPicture: Bool { editingMarks || editingLocal }
    @State var immersive = false
    @State var zoom: CGFloat = 1
    @State var savedZoom: CGFloat = 1
    @State var pan = CGSize.zero
    /// The zoom hint: shown for a moment the first time a photo is zoomed past 1.5×, then not again for that photo.
    @State var zoomHint = false
    @State var zoomHintDone = false
    @State var savedPan = CGSize.zero
    @State var copyToast = false
    @State var cropImage: CropImage?
    @State var browsingPapers: Bool?
    @State var savingRecipe = false
    @AppStorage(ViewModel.histogramKey) var showHistogram = false
    @State var recipeName = ""
    /// Long-press on the picture: the imported photograph while the finger is down.
    @GestureState var comparing = false
    @State var compareEndedAt = Date.distantPast

    var body: some View {
        ZStack(alignment: .bottom) {
            LabBackdrop()

            VStack(spacing: 0) {
                if !immersive {
                    topBar
                        .disabled(model.exporting || model.openingPreview != nil)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                picture
                    // Every photo opens whole: the last one's zoom is not kept (the owner, 2026-11-17). Here, not on
                    // the canvas: that is rebuilt on every render (`.id(renderIdentity)`).
                    .onChange(of: model.editingPhotoID) { _, _ in
                        zoom = 1; savedZoom = 1; pan = .zero; savedPan = .zero; zoomHint = false; zoomHintDone = false
                    }
                    .onChange(of: zoom > 1.5) { _, past in
                        guard past, !zoomHintDone else { return }
                        zoomHintDone = true
                        withAnimation(.easeOut(duration: 0.2)) { zoomHint = true }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 3_000_000_000)
                            withAnimation(.easeOut(duration: 0.4)) { zoomHint = false }
                        }
                    }
                    .onAppear { zoom = 1; savedZoom = 1; pan = .zero; savedPan = .zero }
                if !immersive {
                    EditorDeck(model: model,
                               context: EditContext(
                                openCrop: {
                                    if let image = model.cropSourceImage() { cropImage = CropImage(image: image) }
                                },
                                browseStocks: { browsingPapers = $0 }),
                               stage: $stage, chosen: $chosenTool)
                        .disabled(model.exporting)
                        .opacity(model.exporting ? 0.45 : 1)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .disabled(model.openingPreview != nil)      // until the engine has the photo
                }
            }

            if !immersive, let why = failureMessage {
                notice(why)
            }

            if immersive {
                Button {
                    withAnimation(.snappy(duration: 0.24)) { immersive = false }
                } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .labGlassInteractive(in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.labCream)
                .padding(.trailing, 18)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .transition(.opacity)
            }

            if model.exporting {
                // Modal: nothing on the page may touch the engine until the file is written.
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
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Text(String(localized: "完成前请不要切换 App"))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(24)
                    .frame(maxWidth: 280)
                    .labGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .transition(.opacity)
                .zIndex(10)
                .accessibilityAddTraits(.isModal)
            }

            if let notice = model.exportNotice {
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
                        withAnimation(.easeOut(duration: 0.25)) { if model.exportNotice?.id == notice.id { model.exportNotice = nil } }
                    }
                    .sensoryFeedback(notice.ok ? .success : .error, trigger: notice.id)
                    .accessibilityAddTraits(.isStaticText)
            }

            if copyToast {
                Text(String(localized: "配方已复制"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.labCream)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 38)
                    .labGlass(in: Capsule())
                    .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 66)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.24), value: immersive)
        .statusBarHidden(immersive)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingExport) { ExportSheet(model: model) }
        .sheet(isPresented: $showingDiagnostics) { diagnosticsSheet }
        .alert(String(localized: "存为配方"), isPresented: $savingRecipe) {
            TextField(String(localized: "名字"), text: $recipeName)
            Button(String(localized: "取消"), role: .cancel) {}
            Button(String(localized: "存")) { model.saveCurrentRecipe(named: recipeName) }
        } message: {
            Text(String(localized: "胶片、相纸、曝光、效果、片边、日期和后期都会存进去；裁剪不会。"))
        }
        .sheet(item: Binding(get: { browsingPapers.map(BrowseStocks.init) }, set: { browsingPapers = $0?.papers })) {
            StockBrowser(model: model, papers: $0.papers)
        }
        .fullScreenCover(item: $cropImage) { item in
            CropScreen(image: item.image,
                       onDone: { model.setCrop($0); cropImage = nil },
                       onCancel: { cropImage = nil },
                       crop: model.crop)
        }
#if DEBUG
        .task {
            let environment = ProcessInfo.processInfo.environment
            if let film = environment["SPEKTRAFILM_UI_TEST_FILM"], !film.isEmpty {
                model.filmChanged(film)
                try? await Task.sleep(for: .seconds(2))
            }
            if let paper = environment["SPEKTRAFILM_UI_TEST_PAPER"], !paper.isEmpty {
                model.paperChanged(paper)
                try? await Task.sleep(for: .seconds(2))
            }
            if let gate = environment["SPEKTRAFILM_UI_TEST_GATE"], !gate.isEmpty {
                model.setOverscanFormat(gate)
            }
            if let orientation = environment["SPEKTRAFILM_UI_TEST_ORIENTATION"],
               let requested = FilmStripOrientation(rawValue: orientation) {
                model.setStripOrientation(requested)
            }
            if environment["SPEKTRAFILM_UI_TEST_BORDER"] == "1" {
                model.setFilmBorderEnabled(true)
                try? await Task.sleep(for: .seconds(8))
            }
            if environment["SPEKTRAFILM_UI_TEST_DATE"] == "1" {
                model.setDateBackEnabled(true)
                try? await Task.sleep(for: .seconds(6))
            }

            if environment["SPEKTRAFILM_UI_TEST_IMMERSIVE"] == "1" {
                immersive = true
            }
            if let value = environment["SPEKTRAFILM_UI_TEST_ZOOM"],
               let requested = Double(value) {
                zoom = min(max(CGFloat(requested), 1), 4)
                savedZoom = zoom
            }
            if let value = environment["SPEKTRAFILM_UI_TEST_EXPOSURE"],
               let requested = Double(value) {
                model.parameterChanged(FilmParam.exposureCompensation.key, requested)
                try? await Task.sleep(for: .seconds(8))
            }
        }
#endif
    }

    // MARK: - top bar

    /// Back, the film and paper (to the 胶片 stage), and the whole-photo actions: undo, redo,
    /// export, more. Tools live in the deck, never here.
    var topBar: some View {
        HStack(spacing: 6) {
            Button { model.closeEditor() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .labGlassInteractive(in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "返回照片墙"))

            Button {
                withAnimation(.easeOut(duration: 0.18)) { stage = .film; chosenTool[.film] = "film" }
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

            Button { showingExport = true } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .labGlassInteractive(in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.editor.pictureSize == nil)
            .opacity(model.editor.pictureSize == nil ? 0.4 : 1)
            .accessibilityLabel(String(localized: "导出"))

            Menu {
                if let id = model.editingPhotoID {
                    Button {
                        model.copyRecipe(from: id)
                        copyToast = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(2))
                            copyToast = false
                        }
                    } label: {
                        Label(String(localized: "复制这张照片的配方"), systemImage: "doc.on.doc")
                    }
                }
                Button { recipeName = model.currentLookName; savingRecipe = true } label: {
                    Label(String(localized: "存为配方…"), systemImage: "wand.and.stars")
                }
                Toggle(isOn: Binding(get: { showHistogram }, set: { showHistogram = $0; model.refreshHistogram() })) {
                    Label(String(localized: "直方图"), systemImage: "chart.bar.xaxis")
                }
                Button { showingDiagnostics = true } label: {
                    Label(String(localized: "诊断信息"), systemImage: "info.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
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

