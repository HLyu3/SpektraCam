//  CameraView.swift — load a roll, then shoot. Every frame goes straight to the wall,
//  developed later on the roll it was shot on.

import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct CameraView: View {
    var model: ViewModel
    @Environment(\.dismiss) var dismiss
    /// How the camera closes when it is laid over the tabs (`MainTabs`, faded in and out) rather than presented.
    var close: (() -> Void)? = nil
    /// False while the page waits off screen (`MainTabs` keeps it built): camera stopped, shutter buttons not ours.
    var active = true
    func leave() { if let close { close() } else { dismiss() } }
    @State var camera = CameraController.shared
    /// Held, not observed: the meter publishes 30 times a second, and redrawing the whole page that often
    /// lost taps on its menus. Only `LevelOverlay` watches it.
    @State var level = LevelMeter()
    /// RAW by default, film or no film (the owner, 2026-11-17): ProRAW, or single-frame RAW without it (`chosen`).
    @AppStorage("SpektraLab.cameraFormat") var format = CameraController.Format.proRAW.rawValue
    @AppStorage("SpektraLab.cameraRoll") var roll = StockCatalog.defaultFilm
    /// A paper picked in the 冲印 menu for this visit, and the roll it was picked for: another roll is on its
    /// recommended paper. Kept with its roll rather than cleared on a roll change — clearing it was a second update
    /// right after the roll's, and the roll shelf twitched.
    @State var paperPick: (roll: String, paper: String)?
    var rollPaper: String? { paperPick?.roll == roll ? paperPick?.paper : nil }
    /// The size to shoot, in MP; 0 = the lens's largest.
    @AppStorage("SpektraLab.cameraSizeMP") var sizeMP = 12   // ProRAW 12 MP by default (48 MP files are ~75 MB and slow to develop)
    @AppStorage("SpektraLab.cameraFlash") var flash = CameraController.Flash.off.rawValue
    @AppStorage("SpektraLab.cameraGrid") var showGrid = true
    @AppStorage("SpektraLab.cameraLevel") var showLevel = true
    @AppStorage("SpektraLab.cameraToPhotos") var toPhotos = false
    @AppStorage("SpektraLab.haptics") var haptics = true
    /// Develop every shot with the roll's look and put the print in Photos.
    /// The viewfinder in the roll's colours (a cube baked through the engine), or plain.
    @AppStorage("SpektraLab.cameraFilmLook") var filmLook = true
    /// The lens row's labels: "x" zoom factors as the Camera app shows them (0.5, 1×, 2, 4), or "mm" focal lengths.
    @AppStorage("SpektraLab.cameraLensLabel") var lensLabel = "x"
    @State var finder = FilmViewfinderRenderer.shared
    @State var baking = false
    @State var choosingRoll = false
    @State var choosingFormat = false
    @State var savingCombo = false
    @State var renaming: SavedRecipe?
    @State var comboName = ""
    @State var ready = false
    @State var problem: String?
    @State var pending = 0
    @State var shot = 0
    @State var blink = false
    @State var last: UIImage?
    @State var status = CameraController.Status()
    @State var histogram = HistogramFeed()
    @State var lens: String?
    /// The back camera's focal length, 35 mm equivalent: a lens and its digital zoom (`aim`).
    @State var focal: Double = 24
    @State var showingSettings = false
    /// The controls turned upright for how the phone is held (`LevelMeter.uiTurn`); the layout stays portrait.
    @State var turn: Double = 0
    @State var deletingLast = false
    /// The newest shot this camera put in the library (a 无胶卷 shot goes to Photos, not here).
    /// The last shot in 底片; nil when the last one was 无胶卷 (it went to Photos only).
    var latestShot: LibraryPhoto? {
        lastPlain ? nil : model.library.filter(\.captured).max { $0.createdAt < $1.createdAt }
    }
    @State var lastPlain = false
    /// Single-frame RAW cannot zoom in the sensor (and refuses any digital zoom): only the lenses' own lengths.
    var lensesOnly: Bool { chosen == .raw }
    @State var front = false
    /// The front camera framing landscape (its square sensor), and its zoom factor.
    @State var frontLandscape = false
    @State var frontZoom: Double = 1
    @State var turningFrame = false
    /// The opening: the viewfinder appears through an iris that opens once the camera runs, and sharpens as it does
    /// (it hid the beat between the page and the first frames that read as a stall).
    @State var irisOpen = false
    /// A narrow phone (a Pro, an SE: under 420 pt) — the rows are laid out tighter.
    @State var narrow = false
    @State var pro = false
    @State var proControl: ProControl = .exposure
    @State var focusPoint: CGPoint?
    /// Camera's box: it lands from a little larger, then dims and waits, then goes.
    @State var focusPop = false
    @State var focusDim = false
    @State var focusShown = 0
    @State var dragFrom: Float?
    @State var aeLocked = false
    @State var viewfinderSize = CGSize.zero

    enum ProControl: String, CaseIterable { case exposure = "±EV", shutter = "快门", iso = "ISO", white = "色温" }

    /// The format a shot is taken in: the one picked, film or no film (the owner, 2026-11-17: some want HEIF on a roll;
    /// the format sheet warns that a HEIF's tone, colour and sharpening are doubled by the film). A phone without
    /// ProRAW (not a Pro) shoots single-frame RAW for it where it has that.
    var chosen: CameraController.Format {
        let f = CameraController.Format(rawValue: format) ?? .heif
        // No ProRAW on this phone (not a Pro): single-frame RAW where it has it, HEIF only where it has neither.
        if ready && f == .proRAW && !status.proRAW { return status.bayer ? .raw : .heif }
        if ready && f == .raw && !status.bayer { return .heif }
        return f
    }

    /// The roll "" is no film: plain viewfinder, the camera's own file straight into Photos.
    var noFilm: Bool { roll.isEmpty }

    /// The size for `chosen`: ProRAW comes at 12 or 48 MP, so a 24 MP HEIF choice shoots ProRAW at 48.
    var chosenMP: Int { chosen == .proRAW && sizeMP == 24 ? 48 : sizeMP }

    /// What the roll prints on, under the strip.
    var rollSubtitle: String {
        guard let look = model.rollRecipe(roll, paper: rollPaper) else { return String(localized: "不冲洗 · 原始文件直接存进“照片”") }
        if model.catalog.isSlide(look.filmStock) { return String(localized: "反转片 · 直接扫描，不印放") }
        let paper = String(localized: "相纸 · ") + model.filmName(for: look.printStock)
        return roll.hasPrefix("recipe:") ? String(localized: "配方 · \(model.filmName(for: look.filmStock)) · ") + paper : paper
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            // The viewfinder's place is always the 3:4 box; a landscape front-camera frame sits in its middle with black
            // above and below, as in Camera (sized to itself, it jumped up and left a black band under it).
            Color.black
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .overlay {
                    viewfinder
                        .overlay {
                            // Seven blades closing over the viewfinder, opening (and turning) as a lens's aperture does.
                            ZStack {
                                ApertureBlades(open: irisOpen ? 1 : 0)
                                    .fill(Color(white: 0.07), style: FillStyle(eoFill: true))
                                ApertureBlades(open: irisOpen ? 1 : 0, edgesOnly: true)
                                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
                            }
                            .allowsHitTesting(false)
                        }
                        .clipped()
                }
            lensDial
            Spacer(minLength: 4)
            rollCarousel
            shutterRow
        }
        // Format and size go to the camera together (one pipeline rebuild, `setMode`).
        // The probe's answer (ProRAW, RAW) changes `chosen` on a phone without ProRAW: the camera follows it.
        .onChange(of: "\(format)|\(sizeMP)|\(noFilm)|\(status.proRAW)|\(status.bayer)") { _, _ in
            // ProRAW comes at 12 or 48 MP; an older 24 MP choice under ProRAW becomes 48.
            if format == CameraController.Format.proRAW.rawValue, sizeMP == 24 { sizeMP = 48; return }
            camera.setMode(chosen, mp: chosenMP)
            if ready && !front { lens = nil; aim(focal) }      // RAW snaps to a lens; the others may zoom
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 420 } action: { narrow = $0 }   // 17 Pro 402, 14 Pro 393, SE 375; Pro Max 440
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden(active)   // not while waiting off screen
        // Built once and kept (`MainTabs`): the camera runs only while the page is up.
        .task(id: active) {
            guard active else { camera.stop(); level.stop(); irisOpen = false; return }
            // Every visit starts on the back camera (below), so the page's own front state starts over too: kept from the
            // last visit, it showed the front camera's controls over the back camera.
            front = false
            frontLandscape = false
            camera.setFrontLandscape(false)
            // HEIF was the default for a few hours of 2026-11-17: a phone that kept it gets RAW, once.
            if !UserDefaults.standard.bool(forKey: "SpektraLab.cameraFormatRawDefault") {
                UserDefaults.standard.set(true, forKey: "SpektraLab.cameraFormatRawDefault")
                if format == CameraController.Format.heif.rawValue { format = CameraController.Format.proRAW.rawValue }
            }
            // 12 MP by default (2026-11-17, the owner: 48 MP is too big and slow); a phone left at 48 comes down, once.
            if !UserDefaults.standard.bool(forKey: "SpektraLab.cameraSize12Default") {
                UserDefaults.standard.set(true, forKey: "SpektraLab.cameraSize12Default")
                if sizeMP == 48 { sizeMP = 12 }
            }
            camera.preferredMP = chosenMP
            camera.setFormat(chosen)
            let feed = histogram
            camera.onHistogram = { bins in Task { @MainActor in feed.bins = bins } }
            let finder = finder
            camera.onFrame = { finder.push($0) }
            camera.onLevels = { finder.meter($0) }
            problem = await camera.start()
            ready = problem == nil
            withAnimation(.easeInOut(duration: 0.55)) { irisOpen = true }
            lens = camera.lenses.first { $0.device.deviceType == .builtInWideAngleCamera }?.id
            // The shared camera may still be on the lens (or the front camera) of the last visit: back to the main one.
            if let main = camera.lenses.first(where: { $0.id == lens }) { camera.use(main.device, zoom: 1) }
            focal = Double(camera.lenses.first { $0.id == lens }?.millimetres ?? 24)
            level.start()
            while !Task.isCancelled {
                let next = await camera.status()
                if next != status { status = next }
                finder.setMeter(method: model.rollRecipe(roll, paper: rollPaper)?.exposureMethod ?? "balanced",
                                bias: next.manual ? 0 : next.bias)
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        .onDisappear { camera.stop(); level.stop(); irisOpen = false }
        // The Camera Control button (and the volume buttons) is the shutter while this page is up.
        .onCameraCaptureEvent(isEnabled: active) { event in
            if event.phase == .ended { shoot() }
        }
        .sheet(isPresented: $showingSettings) { SettingsView(model: model) }
        .onReceive(level.$uiTurn) { t in withAnimation(.snappy(duration: 0.3)) { turn = t } }
        .confirmationDialog(String(localized: "删除刚拍的这张？"), isPresented: $deletingLast, titleVisibility: .visible) {
            Button(String(localized: "删除"), role: .destructive) {
                if let latest = latestShot {
                    model.deletePhotos([latest.id])
                    last = model.library.filter(\.captured).max { $0.createdAt < $1.createdAt }?.thumbnail
                    if shot > 0 { shot -= 1 }
                }
            }
        } message: {
            Text(String(localized: "Spektra Cam 里的底片会删掉；已经存进“照片”或冲洗好的成片不受影响。"))
        }
        .alert(String(localized: "存为组合"), isPresented: $savingCombo) {
            TextField(String(localized: "名称"), text: $comboName)
            Button(String(localized: "保存")) {
                if let look = model.rollRecipe(roll, paper: rollPaper) {
                    roll = model.saveCombination(look, named: comboName).roll
                }
            }
            Button(String(localized: "取消"), role: .cancel) {}
        } message: {
            Text(String(localized: "这卷胶片和相纸会出现在胶卷栏最前面，点一下就能装上。"))
        }
        .alert(String(localized: "重命名组合"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(String(localized: "名称"), text: $comboName)
            Button(String(localized: "好")) { if let r = renaming { model.renameRecipe(r.id, to: comboName) } }
            Button(String(localized: "取消"), role: .cancel) {}
        }
        .sheet(isPresented: $choosingRoll) {
            RollSheet(model: model, current: roll) { roll = $0 }.equatable()
        }
        // Picking a roll shows it: a new film under 实景 looked like "the film does nothing".
        .onChange(of: roll) { _, r in
            if !r.isEmpty { filmLook = true }
            // A paper picked off the recommendations is for its roll and this moment: gone once the roll changes
            // (switching back starts on the recommended paper again). It no longer applied the moment the roll
            // changed (`rollPaper`), so clearing it now moves nothing on the page.
            if paperPick != nil { paperPick = nil }
        }
        .task(id: filmLook ? "\(roll)|\(rollPaper ?? "")" : "") {      // a new paper is a new look
            guard filmLook, !noFilm else { finder.setCube(nil, size: 0); return }
            baking = true
            let cube = await model.viewfinderLUT(roll: roll, paper: rollPaper)
            finder.setCube(cube, size: ViewModel.viewfinderLUTSize)
            baking = false
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: shot) { _, _ in haptics }
    }

    // MARK: top

    /// A camera's top plate (no close: the 底片 button bottom left goes back, as Camera's thumbnail does): flash, the exposure as a little LCD (format, shutter, ISO, EV, the
    /// histogram behind them), and the settings menu.
    var topBar: some View {
        HStack(spacing: narrow ? 6 : 8) {
            roundButton(flash == "on" ? "bolt.fill" : flash == "auto" ? "bolt.badge.automatic" : "bolt.slash", String(localized: "闪光灯")) { cycleFlash() }
                .opacity(status.flash ? 1 : 0.35)
                .disabled(!status.flash)
            formatMenu
                .layoutPriority(1)                  // the readout gives way first on a narrow phone
            HStack(spacing: narrow ? 6 : 10) {
                Text(shutterText(status.shutter))
                Text("ISO \(Int(status.iso))")
                if abs(status.bias) >= 0.05 { Text(String(format: "%+.1f", status.bias)) }
            }
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background {
                HistogramFeedView(feed: histogram).opacity(0.35).padding(.vertical, 3)
            }
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
            Menu {
                Toggle(String(localized: "同时存入“照片”"), isOn: $toPhotos)
                Divider()
                Picker(String(localized: "镜头显示"), selection: $lensLabel) {
                    Text(String(localized: "倍率（0.5 · 1 · 2 · 4）")).tag("x")
                    Text(String(localized: "焦段（13 · 24 · 48 · 100 mm）")).tag("mm")
                }
                Toggle(String(localized: "网格"), isOn: $showGrid)
                Toggle(String(localized: "水平仪"), isOn: $showLevel)
                Divider()
                Button { showingSettings = true } label: { Label(String(localized: "设置…"), systemImage: "gearshape") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .rotationEffect(.degrees(turn))
                    .frame(width: 44, height: 44)
                    .labGlassInteractive(in: Circle())
            }
            .accessibilityLabel(String(localized: "相机设置"))
        }
        .foregroundStyle(Color.labCream)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    func roundButton(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .rotationEffect(.degrees(turn))
                .frame(width: 44, height: 44)
                .labGlassInteractive(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// 拍摄格式: this lens's formats at their sizes, beside the shutter.
    // A sheet, not a system menu: a menu showed the titles only, and these choices need their explanation.
    var formatMenu: some View {
        Button { choosingFormat = true } label: {
            HStack(spacing: 3) {
                Text(chosen.title).font(.system(size: 13, weight: .heavy))
                if status.megapixels > 0, chosen != .raw {
                    Text("\(status.megapixels)").font(.system(size: 11, weight: .semibold, design: .monospaced)).opacity(0.75)
                }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
            }
            .foregroundStyle(Color.labRed)
            .padding(.horizontal, 11)
            .frame(height: 44)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "拍摄格式 \(chosen.title)，\(status.megapixels) MP，点按更改"))
        .sheet(isPresented: $choosingFormat) {
            FormatSheet(modes: CaptureMode.available(sizes: status.sizes, proRAW: status.proRAW, bayer: status.bayer),
                        heifOnFilm: !noFilm && chosen == .heif,
                        isOn: { $0.format == chosen && ($0.format == .raw || $0.megapixels == status.megapixels) },
                        pick: { mode in
                            format = mode.format.rawValue
                            sizeMP = mode.megapixels
                            choosingFormat = false
                        })
                .presentationDetents([.medium, .large])
                .presentationBackground(Color.labInk)
        }
    }

}

