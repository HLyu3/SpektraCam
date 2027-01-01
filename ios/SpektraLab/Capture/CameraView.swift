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
    /// 一卷: the film camera to load, wind and rewind by hand.
    var openRoll: () -> Void = {}
    var rollOpen = false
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
    /// A saved recipe with settings of its own whose ★ was tapped off: asked first (`favouriteButton`).
    @State var unstarring: SavedRecipe?
    @State var comboName = ""
    @State var ready = false
    @State var problem: String?
    @State var pending = 0
    @State var shot = 0
    @State var blink = false
    /// 定时拍摄: seconds from the press to the shot (0 = at once; each visit starts there), and what is left of them now.
    @State var delay = 0
    @State var countdown: Int?
    @State var countdownTask: Task<Void, Never>?
    /// 视频模式 (实验性功能; each visit starts on photos, as Camera), and when the recording under way started.
    @AppStorage(Experimental.videoKey) var experimental = Experimental.video
    @State var videoMode = false
    @State var recordingSince: Date?
    @State var choosingVideo = false
    @State var videoNote: String?
    @State var videoChoice = VideoSettings.saved()
    /// As this lens records it, with the roll that is loaded.
    var videoSettings: VideoSettings {
        var v = videoChoice
        v.film = filmLook && !noFilm
        return v.fitted(to: status.video)
    }
    /// The log curve the viewfinder's frames come in now (拍完再冲).
    var finderLog: VideoSettings.Space? {
        let v = videoSettings
        return videoMode && v.take == .later ? v.captured : nil
    }
    /// The original being recorded.
    @State var clip: UUID?
    static let recorder = FilmVideoRecorder()
    @State var last: UIImage?
    @State var status = CameraController.Status()
    /// The numbers that change all the time: read only inside a `Live`.
    @State var meter = CameraController.Meter()
    @State var histogram = HistogramFeed()
    @State var lens: String?
    /// The back camera's focal length, 35 mm equivalent: a lens and its digital zoom (`aim`).
    @State var focal: Double = 24
    /// A glide between stops waiting to hand over to the next lens (`glide(to:)`).
    @State var glideTask: Task<Void, Never>?
    /// The focal length when a pinch or a drag along the lens stops began: stepless zoom.
    @State var dialFrom: Double?
    /// Counts stops a hand zoom has reached (a tick each, `handZoom`).
    @State var stopTick = 0
    /// A lens change holding the picture (`handOver`): the film viewfinder draws, opaque, over the live preview.
    @State var handingOver = false
    /// Camera's zoom dial (`ZoomDial`) over the viewfinder's foot, up while a pinch or a drag along the stops zooms.
    @State var zoomReadoutShown = false
    @State var handToken = UUID()
    @State var showingSettings = false
    /// The controls turned upright for how the phone is held (`LevelMeter.uiTurn`); the layout stays portrait.
    @State var turn: Double = 0
    @State var deletingLast = false
    /// The last shot in 底片; nil when the last one was 无胶卷 (it went to Photos only).
    var latestShot: LibraryPhoto? {
        lastPlain ? nil : model.library.lazy.filter(\.captured).max { $0.createdAt < $1.createdAt }
    }
    /// What the corner shows: that shot as the wall has it now. The picture kept from the moment of the shot stayed
    /// after the photo was deleted on the wall, over a menu that then deleted the one before it.
    var lastPicture: UIImage? { lastPlain ? last : last.flatMap { _ in latestShot?.thumbnail } }
    @State var lastPlain = false
    /// Single-frame RAW refuses any digital zoom: the sensor stays at 1×, the viewfinder is enlarged instead and the
    /// zoom becomes the shot's crop (`addCapturedShot`) — the stops, drag and pinch work as on the other formats.
    var finderZoom: CGFloat {
        guard chosen == .raw, !front, !videoMode, let l = lensInUse else { return 1 }
        return CGFloat(max(1, focal / Double(l.millimetres)))
    }
    @State var front = false
    /// The zoom stop last tapped: hand zoom runs from it to 5× it (`lensRange`); 0 = the lens's own length.
    @State var baseStop = 0
    /// The front camera framing landscape (its square sensor), and its zoom factor.
    @State var frontLandscape = false
    @State var frontZoom: Double = 1
    @State var turningFrame = false
    /// The front / back flip under way (`flipButton`), and the picture's turn about its upright axis.
    @State var flipping = false
    @State var flipAngle: Double = 0
    /// The words the round preview switch has no room for, shown a moment after each tap (`previewToggle`).
    @State var previewNoteTick = 0
    @State var previewNoteShown = false
    /// The opening: the viewfinder appears through an iris that opens once the camera runs, and sharpens as it does
    /// (it hid the beat between the page and the first frames that read as a stall).
    @State var irisOpen = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.labWindowSize) var windowSize
    /// A narrow phone (a Pro, an SE: under 420 pt) — the rows are laid out tighter.
    @State var narrow = false
    /// The window's right safe inset: the folded iPhone Duo's status bar strip (see `sideStrip`). From the root:
    /// measured here, laying the column out into the strip zeroed it and the page flipped every frame.
    @Environment(\.labTrailingInset) var trailingInset
    @Environment(\.labHomeStrip) var homeStrip
    var sideStrip: Bool { LabLayout.cameraInStrip(width: windowSize.width, trailing: trailingInset) }
    /// A wide window on its side (the Duo open, an iPad landscape): controls in the black bars beside the box.
    var sideways: Bool { LabLayout.isWide(windowSize.width) && LabLayout.toolsBeside(windowSize) }
    /// The picture over the whole screen, as Camera: the folded Duo, and an iPad (a wide window ≥ 700 pt both ways —
    /// the open Duo is 669 pt one way and keeps Camera's box between black bars there).
    /// Controls lie straight on the picture with no surface (an iPad, `padLayout`).
    var bare: Bool { fullScreen && !sideStrip }      // an iPad, either way up
    var fullScreen: Bool { sideStrip || (LabLayout.isWide(windowSize.width) && min(windowSize.width, windowSize.height) >= 700) }
    /// The viewfinder's shape follows the camera's frames, not the window: 4:3 only when they come landscape.
    var finderLandscape: Bool { front ? frontLandscape : status.framesLandscape }
    @State var pro = false
    /// The four manual controls' row, raised inside the viewfinder by 调节 (Camera's ƒ / ⋯ row); a chip there opens its dial.
    @State var paramRow = false
    /// The roll shelf open (the phone's bottom panel, the landscape rails). Not kept: every visit starts closed, and a
    /// kept "open" showed the shelf on the first visit after launch.
    @State var shelfOpen = false
    @State var proControl: ProControl = .exposure
    @State var focusPoint: CGPoint?
    /// Camera's box: it lands from a little larger, then dims and waits, then goes.
    @State var focusPop = false
    @State var focusDim = false
    @State var focusShown = 0
    /// The controls floating over the picture, in window coordinates: the preview's gestures stay out of them.
    @State var finderControls: [String: CGRect] = [:]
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

    /// The viewfinder's box (3:4, or 4:3 for landscape frames) with its iris.
    func viewfinderBox(inner: Bool = true) -> some View {
        // The viewfinder's place is always the 3:4 box; a landscape front-camera frame sits in its middle with black
        // above and below, as in Camera (sized to itself, it jumped up and left a black band under it).
        // Landscape frames (`Status.framesLandscape`: an iPad on its side, the Duo open and upright) make it 4:3.
        // `inner` false (the folded Duo): the picture fills the whole screen, as Camera does there.
        Color.black
            .finderShape(inner ? (!front && status.framesLandscape ? 4.0 / 3.0 : 3.0 / 4.0) : nil)   // the front sensor reads 0° (landscape) upright
            .overlay {
                viewfinder
                    // Camera's flip: the held, blurred picture turns edge-on, the other camera turns in behind it.
                    .rotation3DEffect(.degrees(flipAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
                    .overlay {
                        // Seven blades closing over the viewfinder, opening (and turning) as a lens's aperture does.
                        // Reduce Motion: a plain fade from black instead of turning blades.
                        if reduceMotion {
                            Color(white: 0.07).opacity(irisOpen ? 0 : 1).allowsHitTesting(false)
                        } else {
                        ZStack {
                            ApertureBlades(open: irisOpen ? 1 : 0)
                                .fill(Color(white: 0.07), style: FillStyle(eoFill: true))
                            ApertureBlades(open: irisOpen ? 1 : 0, edgesOnly: true)
                                .stroke(Color.white.opacity(0.18), lineWidth: 1)
                        }
                        .allowsHitTesting(false)
                        }
                    }
                    .clipped()
            }
            // As Camera: the box never moves or changes size. The focal stops float over the picture's foot; the roll
            // shelf or a control's dial rises from the bottom INSIDE it, see-through, and lifts the stops above itself.
            .overlay(alignment: .bottom) {
                // `inner` false: the folded Duo lays the stops and the panel into its floating foot itself.
                // Sideways the shelf and the dials open in the black bars beside the box, only the stops stay on it.
                if inner {
                VStack(spacing: 0) {
                    // With a card they rise by exactly the shutter's lift, so the two move as one (`blocked` counts it in).
                    lensDial.offset(y: cardOpen ? -Self.shutterLift : 0).padding(.bottom, 8)
                    if !sideways && !phoneLayout { finderPanel }
                }
                .finderClear("bottom", $finderControls)
                }
            }
            .clipped()
    }

    /// What rises inside the viewfinder: a control's dial while its chip is on, else the roll shelf while open.
    @ViewBuilder var finderPanel: some View {
        if pro {
            adjustDial
                .padding(.vertical, 4)
                .finderGlass()
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if paramRow {
            HStack(spacing: 6) {
                ForEach(ProControl.allCases, id: \.self) { paramChip($0) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: 520)
            .finderGlass()
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if shelfOpen {
            rollCarousel
                .padding(.vertical, 8)
                .foregroundStyle(Color.labCream)
                .finderGlass()
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    var body: some View {
        #if DEBUG
        let _ = (Tour.drawn += 1)
        #endif
        // As Camera on the iPhone Duo (the owner's screenshots, 2026-12-07): open and held sideways, a 3:4 box between
        // black bars, settings left, shutter right; open and held upright (landscape frames), the phone's layout round a
        // 4:3 box; folded, the picture fills the screen and every control floats on it.
        Group {
            if bare {
                padLayout
            } else if sideways {
                sidewaysLayout
            } else if fullScreen {
                foldedLayout
            } else {
                // As Camera on the phone: the box sits low, just over the shutter; the room left over goes above it.
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 4)
                    viewfinderBox()
                    Spacer(minLength: 20).frame(maxHeight: 20)   // measured against Camera on the 17 Pro Max
                    // The settings card stands where the controls were (they keep the room, so the box never moves).
                    controlRows
                        .overlay(alignment: .bottom) {
                            // Both always there, under the screen's edge, and only moved: made as they opened, the first frame came
                            // 30–70 ms late (41 canisters to draw). Further down than their own height: their ground goes on behind the home indicator.
                            ZStack(alignment: .bottom) {
                                card(open: shelfOpen) { rollCard }
                                card(open: pro || paramRow) { paramCard }
                            }
                        }
                }
                .animation(Self.stripMotion, value: shelfOpen)
                .animation(Self.stripMotion, value: pro)
                .animation(Self.stripMotion, value: paramRow)
            }
        }
        // Format and size go to the camera together (one pipeline rebuild, `setMode`).
        // The probe's answer (ProRAW, RAW) changes `chosen` on a phone without ProRAW: the camera follows it.
        .onChange(of: "\(format)|\(sizeMP)|\(noFilm)|\(status.proRAW)|\(status.bayer)") { _, _ in
            // ProRAW comes at 12 or 48 MP; an older 24 MP choice under ProRAW becomes 48.
            if format == CameraController.Format.proRAW.rawValue, sizeMP == 24 { sizeMP = 48; return }
            camera.setMode(chosen, mp: chosenMP)
            if ready && !front { lens = nil; aim(focal) }      // RAW snaps to a lens; the others may zoom
        }
        // 视频模式: the lens's video format, the mic in, the picture whole in the box; and back.
        .onChange(of: videoMode ? videoSettings : nil) { _, v in
            camera.setVideo(v)
            finder.fit = v != nil
        }
        .onChange(of: videoMode) { _, on in
            stopCountdown()
            Task { await camera.setMicrophone(on) }
        }
        .onChange(of: videoChoice) { videoChoice.save() }
        .onChange(of: experimental) { _, on in
            guard !on else { return }
            if recordingSince != nil { stopVideo() }
            videoMode = false
        }
        // iOS stops the camera and the encoder of an app that is left: ended here, or the whole recording was lost.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            if recordingSince != nil { stopVideo() }
            stopCountdown()
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 420 } action: { narrow = $0 }   // 17 Pro 402, 14 Pro 393, SE 375; Pro Max 440
        .frame(maxWidth: LabLayout.isWide(windowSize.width) ? .infinity : nil)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)   // a camera's controls sit in fixed rows around the viewfinder
        // Not while waiting off screen; not on the folded Duo either: its status bar has a strip of its own, the clock
        // over the settings column (a tap up there is the system's: Control Center).
        .statusBarHidden(active || rollOpen)      // as Camera: the picture, not the clock (the folded Duo's strip too)
        // Built once and kept (`MainTabs`): the camera runs only while the page is up.
        .task(id: active) {
            guard active else {
                stopCountdown(); delay = 0
                if recordingSince != nil { stopVideo() }
                videoMode = false
                // The page sinks with its last picture on it. The film camera takes the phone's over: at once then.
                if !rollOpen { try? await Task.sleep(for: .seconds(0.45)) }
                guard !Task.isCancelled else { return }         // back already
                camera.stop(); level.stop(); irisOpen = false; return
            }
            let came = ContinuousClock.now
            // Every visit starts on the back camera (below), so the page's own front state starts over too: kept from the
            // last visit, it showed the front camera's controls over the back camera.
            front = false
            frontLandscape = false
            paramRow = false
            shelfOpen = false      // each visit starts on the bare picture, as Camera (the shelf now lies over it)
            pro = false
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
            let recorder = Self.recorder
            camera.onVideoSample = { recorder.append(video: $0) }
            camera.onAudioSample = { recorder.append(audio: $0) }
            let refused = await camera.start()
            // Until the page is up: drawn anew on its way, it stood still for some frames.
            try? await Task.sleep(until: came + .seconds(0.45), clock: .continuous)
            guard !Task.isCancelled else { return }      // left again meanwhile: the level would run on off screen
            problem = refused
            ready = problem == nil
            camera.recentre()
            aeLocked = false
            focusPoint = nil
            lens = camera.lenses.first { $0.device.deviceType == .builtInWideAngleCamera }?.id
            // The shared camera may still be on the lens (or the front camera) of the last visit: back to the main one.
            if let main = camera.lenses.first(where: { $0.id == lens }) { camera.use(main.device, zoom: 1) }
            focal = Double(camera.lenses.first { $0.id == lens }?.millimetres ?? 24)
            level.start()
            let first = await camera.status()
            guard !Task.isCancelled else { return }
            meter.read(first)
            status = first
            await Task.yield()          // the page is drawn with all of it before the blades turn
            withAnimation(.easeInOut(duration: 0.55)) { irisOpen = true }
            #if DEBUG
            if DebugHooks.timer > 0 { delay = DebugHooks.timer }
            if DebugHooks.papers { shelfOpen = true }
            Task { await DebugHooks.burst(model, flip: { front = true; if let f = camera.frontLens { camera.use(f.device) } }, press: pressShutter) }
            Task { await DebugHooks.videoModes() }
            Task { await DebugHooks.film(model, video: { videoMode = $0 }, start: startVideo, stop: stopVideo, close: leave) }
            #endif
            while !Task.isCancelled {
                var next = await camera.status()
                meter.read(next)
                (next.shutter, next.iso, next.bias, next.temperature) = (status.shutter, status.iso, status.bias, status.temperature)
                if next != status { status = next }
                finder.setMeter(method: model.rollRecipe(roll, paper: rollPaper)?.exposureMethod ?? "balanced",
                                bias: next.manual ? 0 : meter.bias)
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        .onDisappear { camera.stop(); level.stop(); irisOpen = false }
        .modifier(CameraInterruptions(session: camera.session, active: active, problem: $problem) { problem = await camera.start() })
        // The Camera Control button (and the volume buttons) is the shutter while this page is up.
        .shutterButtons(on: active, pressShutter)
#if DEBUG
        .onTour { if $0 == "camera:shelf" { shelfOpen.toggle() } else if $0 == "camera:params" { paramRow.toggle() } }
#endif
        .sheet(isPresented: $showingSettings) { SettingsView(model: model).statusBarHidden(true) }
        .onReceive(level.$uiTurn) { t in withAnimation(.labChoice) { turn = t } }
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
        // Picking a roll shows it: a new film under 实景 looked like "the film does nothing".
        .onChange(of: roll) { _, r in
            if !r.isEmpty { filmLook = true }
            // A paper picked off the recommendations is for its roll and this moment: gone once the roll changes
            // (switching back starts on the recommended paper again). It no longer applied the moment the roll
            // changed (`rollPaper`), so clearing it now moves nothing on the page.
            if paperPick != nil { paperPick = nil }
        }
        .task(id: filmLook ? "\(roll)|\(rollPaper ?? "")|\(finderLog?.rawValue ?? "")" : "") {      // a new paper is a new look
            guard filmLook, !noFilm else { finder.setCube(nil, size: 0); baking = false; return }
            baking = true
            let log = finderLog
            let cube = await model.viewfinderLUT(roll: roll, paper: rollPaper, log: log)
            guard !Task.isCancelled else { return }      // another roll since: a slow old one must not cover the new one's look
            finder.setCube(cube, size: ViewModel.viewfinderLUTSize, log: log != nil)
            baking = false
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: shot) { _, _ in haptics }
        .libraryNote(model)
    }

    // MARK: top

    /// The top (the owner, 2026-12-12: as it was before the 2.2.1 redesign, the manual controls stay below the
    /// picture): flash · format · the readout over a live histogram · the next frame (on its own, the owner) · ⋯.
    var topBar: some View {
        HStack(spacing: narrow ? 6 : 8) {
            flashButton
            formatMenu.lineLimit(1).fixedSize()
                .layoutPriority(1)                  // the readout gives way first on a narrow phone
            readout
            if !noFilm {
                frameCounter.accessibilityLabel(String(localized: "下一格 \(CameraBody.nextFrame)"))
            }
            moreMenu
        }
        .foregroundStyle(Color.labCream)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .environment(\.labBare, true)      // as Camera's top row: icons and words on the black, no glass round them
        // One piece as the page rises: the ISO and the format's size, first known on the way, stood waiting at the top.
        // (Not the whole page: the finder's controls would report their place, and redraw the page, every frame.)
        .geometryGroup()
    }

    /// Shutter, ISO and bias over a faint histogram: the camera's LCD.
    var readout: some View {
        Live { HStack(spacing: narrow ? 6 : 10) {
            Text(shutterText(meter.shutter))
            if meter.iso > 0 { Text("ISO \(Int(meter.iso))") }
            if abs(meter.bias) >= 0.05 { Text(String(format: "%+.1f", meter.bias)) }
        }
        .font(.system(.caption2, design: .monospaced, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 34)
        .background {
            HistogramFeedView(feed: histogram).opacity(0.35).padding(.vertical, 3)
        }
        .contentShape(Rectangle())
        }
        .onTapGesture { toggleAdjust() }                // as 调节 does
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(String(localized: "点按打开或收起手动调节"))
        .accessibilityHidden(!ready)           // no camera: nothing in it to read
    }

    var flashButton: some View {
        roundButton(flash == "on" ? "bolt.fill" : flash == "auto" ? "bolt.badge.automatic" : "bolt.slash", String(localized: "闪光灯")) { cycleFlash() }
            .opacity(status.flash ? 1 : 0.35)
            .disabled(!status.flash)
    }

    var moreMenu: some View {
        Menu {
            if !videoMode {
                Picker(selection: $delay) {
                    Text(String(localized: "关")).tag(0)
                    ForEach([3, 10], id: \.self) { Text(String(localized: "\($0) 秒")).tag($0) }
                } label: { Label(String(localized: "定时拍摄"), systemImage: "timer") }
                .pickerStyle(.menu)
                Divider()
            }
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
                .font(.system(.body, weight: .semibold))
                .rotationEffect(.degrees(turn))
                .frame(width: 44, height: 44)
                .labGlassInteractive(in: Circle())
        }
        .accessibilityLabel(String(localized: "相机设置"))
    }

    func roundButton(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(.system(.callout, weight: .semibold))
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
        Button { if videoMode { choosingVideo = true } else { choosingFormat = true } } label: {
            HStack(spacing: 3) {
                if videoMode {
                    Text(videoSettings.label).font(.system(.footnote, design: .monospaced, weight: .heavy))
                } else {
                    Text(chosen.title).font(.system(.footnote, weight: .heavy))
                }
                if !videoMode, status.megapixels > 0, chosen != .raw {
                    Text("\(status.megapixels)").font(.system(.caption2, design: .monospaced, weight: .semibold)).opacity(0.75)
                }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
            }
            .foregroundStyle(Color.labRed)
            .padding(.horizontal, 11)
            .frame(height: 44)
            .labGlassInteractive(in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(videoMode ? String(localized: "视频格式 \(videoSettings.label)，点按更改")
                                      : String(localized: "拍摄格式 \(chosen.title)，\(status.megapixels) MP，点按更改"))
        .disabled(recordingSince != nil)
        .anchoredPanel(isPresented: $choosingVideo, anchored: LabLayout.isWide(windowSize.width),
                       arrowEdge: LabLayout.isWide(windowSize.width) ? .leading : .top) {
            VideoSheet(choice: $videoChoice, now: videoSettings, offer: status.video)
                .statusBarHidden(true)
        }
        .anchoredPanel(isPresented: $choosingFormat, anchored: LabLayout.isWide(windowSize.width),
                       arrowEdge: LabLayout.isWide(windowSize.width) ? .leading : .top) {
            FormatSheet(modes: CaptureMode.available(sizes: status.sizes, proRAW: status.proRAW, bayer: status.bayer),
                        heifOnFilm: !noFilm && chosen == .heif,
                        isOn: { $0.format == chosen && ($0.format == .raw || $0.megapixels == status.megapixels) },
                        pick: { mode in
                            format = mode.format.rawValue
                            sizeMP = mode.megapixels
                            choosingFormat = false
                        })
                .statusBarHidden(true)   // a sheet sets the status bar itself: keep the camera's hidden
        }
    }

}
