//  CameraView+Controls.swift — the manual controls' values and sliders, the roll shelf with its canisters, and the shutter row.
//  Split out of CameraView.swift (2026-12-03).

import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

extension CameraView {
    // MARK: pro

    /// What a manual control reads now.
    func proValue(_ c: ProControl) -> String {
        switch c {
        case .exposure: String(format: "%+.1f EV", meter.bias)
        case .shutter: shutterText(meter.shutter)
        case .iso: "ISO \(Int(meter.iso))"
        case .white: "\(Int(meter.temperature)) K"
        }
    }

    /// Back to automatic for a control that is manual now; nil while it is automatic (±EV is always "automatic").
    func proAuto(_ c: ProControl) -> (() -> Void)? {
        switch c {
        case .exposure: nil
        case .shutter, .iso: status.manual ? { camera.setAutoExposure() } : nil
        case .white: status.wbLocked ? { camera.setTemperature(nil) } : nil
        }
    }

    func proSliderBare(_ c: ProControl) -> some View {
        Live { proTrack(c).accessibilityLabel(tr(c.rawValue)).accessibilityValue(proValue(c)) }
    }

    @ViewBuilder
    private func proTrack(_ c: ProControl) -> some View {
        switch c {
        case .exposure:
            LabSlider(value: Binding(get: { Double(meter.bias) },
                                     set: { meter.bias = Float(($0 * 10).rounded() / 10); camera.setBias(meter.bias) }),
                      range: Double(max(status.minBias, -3))...Double(min(status.maxBias, 3)))
        case .shutter:
            // Logarithmic: equal steps are equal stops.
            Slider(value: Binding(get: { log2(max(meter.shutter, 1e-6)) },
                                  set: { meter.shutter = pow(2, $0); camera.setManual(shutter: pow(2, $0), iso: nil) }),
                   in: log2(status.minShutter)...log2(max(status.maxShutter, status.minShutter * 2)))
        case .iso:
            Slider(value: Binding(get: { log2(Double(max(meter.iso, 1))) },
                                  set: { meter.iso = Float(pow(2, $0)); camera.setManual(shutter: nil, iso: Float(pow(2, $0))) }),
                   in: log2(Double(status.minISO))...log2(Double(max(status.maxISO, status.minISO * 2))))
        case .white:
            Slider(value: Binding(get: { Double(meter.temperature) },
                                  set: { meter.temperature = Float($0); camera.setTemperature(Float($0)) }),
                   in: 2500...9000, step: 50)
        }
    }

    /// A control row: the "A" switch (lit while automatic; tapping it while manual goes back to auto).
    /// The "A" switch: lit while automatic; a tap while manual goes back to auto.
    func autoSwitch(_ auto: (() -> Void)?) -> some View {
        Button { auto?() } label: {
            Text("A")
                .font(.system(.footnote, weight: .bold))
                .foregroundStyle(auto == nil ? Color.black : Color.labCream)
                .frame(width: 34, height: 34)
                .background(auto == nil ? Color.labCream : Color.clear, in: Circle())
                .overlay(Circle().stroke(Color.labCream, lineWidth: 1.5))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(auto == nil ? String(localized: "自动") : String(localized: "恢复自动"))
    }

    // MARK: roll and shutter

    /// The rolls as canisters on a shelf: no film, the saved recipes, the films (favourites first). The loaded one
    /// is lit and named underneath, with what it prints on; the grid at the end opens every roll.
    var rollCarousel: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                rollStrip
                allRollsButton
            }
            rollNamePaper
            .lineLimit(1)
            .truncationMode(.middle)
            // Clear of the star at the edge, whatever the paper's name and the phone's width.
            .padding(.horizontal, 60)
            // Name and paper centred on the screen; the star at the row's edge, out of the way of the symmetry.
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                if !roll.isEmpty { favouriteButton.padding(.trailing, 14) }
            }
        }
        // Folded Duo: the picture runs under its status bar strip, but taps there are lost — keep 全部 and ☆ out of it.
        .padding(.trailing, sideStrip ? trailingInset : 0)
    }

    private var rollStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: phoneLayout ? 10 : 8) {
                    canisters
                }
                .padding(.horizontal, phoneLayout ? 20 : 12)
                .padding(.vertical, 4)
            }
            // Canisters stop at the 全部 button: unclipped (the folded Duo's foot), they ran under it and took its taps.
            .clipped()
            .contentShape(Rectangle())     // clipping alone still let a hidden canister take the tap
            .onAppear { proxy.scrollTo(roll, anchor: .center) }
            .onChange(of: roll) { _, id in withAnimation(.labRoom) { proxy.scrollTo(id, anchor: .center) } }
            // The phone's card stays when it is put away: back to the loaded roll, once it is out of sight.
            .onChange(of: shelfOpen) { _, open in
                if !open { Task { try? await Task.sleep(for: .seconds(0.5)); proxy.scrollTo(roll, anchor: .center) } }
            }
        }
    }

    private var allRollsButton: some View {
        Button { choosingRoll = true } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(phoneLayout ? .body : .subheadline, weight: .semibold))
                .foregroundStyle(Color.labCream)
                .frame(width: 44, height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "全部胶卷"))
        .anchoredPanel(isPresented: $choosingRoll, anchored: LabLayout.isWide(windowSize.width), arrowEdge: .top) { rollSheet.statusBarHidden(true) }
    }

    /// The phone's card: the loaded roll's name and how it looks, the rolls across all of it, and its paper in a row of its own.
    var rollCard: some View {
        let look = model.rollRecipe(roll, paper: rollPaper), film = look.flatMap { model.catalog.stock($0.filmStock) }
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(roll.isEmpty ? String(localized: "无胶卷") : model.rollTitle(roll)).font(.system(.headline)).truncationMode(.middle)
                    Text(film.map { $0.character ?? $0.kind } ?? rollSubtitle).font(.system(.caption)).foregroundStyle(Color.labDim)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                if !roll.isEmpty { favouriteButton }
                allRollsButton
                cardCloseButton
            }
            .padding(.leading, 6)
            .frame(height: 44)
            Spacer(minLength: 0)
            rollStrip
                .padding(.horizontal, -16)
                // Its ends go under the card's own colour: a mask, and a see-through tile each, had to be put together apart for every frame it moved.
                .overlay {
                    HStack {
                        LinearGradient(colors: [Self.cardGround, Self.cardGround.opacity(0)], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                        Spacer()
                        LinearGradient(colors: [Self.cardGround.opacity(0), Self.cardGround], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                    }
                    .padding(.horizontal, -16)
                    .allowsHitTesting(false)
                }
            Spacer(minLength: 0)
            Group {
                if let look, film != nil {
                    if picksPaper { paperMenu(row: true) }
                    else if roll.hasPrefix("recipe:") {
                        CardRow(title: String(localized: "配方"), value: [look.filmStock, look.printStock].map(model.filmName).joined(separator: " · "))
                    } else {
                        CardRow(title: String(localized: "相纸"), value: model.catalog.isSlide(look.filmStock) ? rollSubtitle : model.filmName(for: look.printStock))
                    }
                } else { Color.clear }
            }
            .frame(height: 40)
        }
    }

    /// Every roll's canister, none first, then saved combinations, then films (favourites first).
    @ViewBuilder var canisters: some View {
        canister(id: "", on: roll.isEmpty) {
            Image(systemName: "circle.slash").font(.system(.callout, weight: .medium))
        }
        // Saved combinations first: their film's canister, a star in the corner.
        ForEach(model.savedRecipes) { saved in
            canister(id: saved.roll, on: saved.roll == roll) {
                if let film = model.catalog.stock(saved.recipe.filmStock) {
                    StockArtwork(stock: film)
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "star.fill").font(.system(size: 8))
                                .foregroundStyle(Color.labRed)
                                .padding(2).background(Color.labInk, in: Circle())
                                .offset(x: -2, y: 2)      // inside the tile: the loaded one's frame and the shelf's edge cut it
                        }
                } else {
                    Image(systemName: "wand.and.stars").font(.system(.callout, weight: .medium))
                }
            }
            .contextMenu {
                Button { renaming = saved; comboName = saved.name } label: { Label(String(localized: "重命名"), systemImage: "pencil") }
                Button(role: .destructive) {
                    model.deleteRecipe(saved.id)
                } label: { Label(String(localized: "删除组合"), systemImage: "trash") }
            }
        }
        ForEach(model.filmsFavouritesFirst) { film in
            canister(id: film.id, on: film.id == roll) { StockArtwork(stock: film) }
        }
    }

    var rollSheet: some View { RollSheet(model: model, current: roll) { roll = $0 }.equatable() }

    /// The loaded roll's name and its paper (the 相纸 chip).
    var rollNamePaper: some View {
        VStack(spacing: 1) {
            Text(roll.isEmpty ? String(localized: "无胶卷") : model.rollTitle(roll))
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(Color.labCream)
            if picksPaper { paperMenu() } else {
                Text(rollSubtitle)
                    .font(.system(.caption2, weight: .medium))
                    .foregroundStyle(Color.labDim)
            }
        }
    }

    /// A film roll's paper is chosen here (the default paper, also in Settings): not a recipe's, a silver film's or a slide's.
    private var picksPaper: Bool { !roll.isEmpty && !roll.hasPrefix("recipe:") && !model.catalog.isMonochrome(roll) && !model.catalog.isSlide(roll) }

    /// 推荐 marks a film's classic pairs.
    private func paperMenu(row: Bool = false) -> some View {
        let recommended = StockCatalog.recommendedPapers(for: roll), film = roll
        let current = model.rollRecipe(roll, paper: rollPaper)?.printStock ?? ""
        return PaperMenu(row: row, film: film, title: row ? model.filmName(for: current) : rollSubtitle, current: current,
                         papers: model.papers.filter { !$0.monochrome }.map { PaperMenu.Item(id: $0.id, name: $0.name) },
                         recommended: recommended,
                         pick: { id in
                             // A recommended paper becomes this film's paper from now on; another, this visit only.
                             if recommended.contains(id) { UserDefaults.standard.set(id, forKey: StockCatalog.filmPaperKey(film)) }
                             paperPick = (film, id)
                         },
                         save: {
                             if let look = model.rollRecipe(roll, paper: rollPaper) {
                                 comboName = "\(model.shortFilmName(for: look.filmStock)) · \(model.shortFilmName(for: look.printStock))"
                                 savingCombo = true
                             }
                         })
            .equatable()
    }

    /// The combination on now (a saved one, or a film on a paper that one was saved as).
    var currentCombination: SavedRecipe? {
        if roll.hasPrefix("recipe:") { return model.savedRecipes.first { $0.roll == roll } }
        guard let look = model.rollRecipe(roll, paper: rollPaper) else { return nil }
        // Only a plain combination: a recipe with settings of its own is another look, whatever its film and paper.
        return model.savedRecipes.first {
            $0.recipe.filmStock == look.filmStock && $0.recipe.printStock == look.printStock && model.isPlainCombination($0)
        }
    }

    /// One tap keeps the film + paper on now as a favourite combination (first on the shelf); on a favourite, takes
    /// it off again.
    var favouriteButton: some View {
        let saved = currentCombination
        return Button {
            if let saved {
                if model.isPlainCombination(saved) { model.deleteRecipe(saved.id) } else { unstarring = saved }
            } else if let look = model.rollRecipe(roll, paper: rollPaper) {
                roll = model.saveCombination(look, named: "").roll
            }
        } label: {
            Image(systemName: saved != nil ? "star.fill" : "star")
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(saved != nil ? Color.labRed : Color.labCream.opacity(0.8))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(saved != nil ? String(localized: "取消收藏这个组合") : String(localized: "收藏这个胶卷和相纸的组合"))
        .confirmationDialog(String(localized: "删除配方「\(unstarring?.name ?? "")」？"),
                            isPresented: Binding(get: { unstarring != nil }, set: { if !$0 { unstarring = nil } }),
                            titleVisibility: .visible, presenting: unstarring) { recipe in
            Button(String(localized: "删除"), role: .destructive) { model.deleteRecipe(recipe.id) }
            Button(String(localized: "取消"), role: .cancel) {}
        } message: { _ in
            Text(String(localized: "它除了胶片和相纸还存着自己的参数，删掉就找不回来了。"))
        }
    }

    func canister<V: View>(id: String, on: Bool, @ViewBuilder face: () -> V) -> some View {
        // On the phone's card as wide as a finger needs (44 pt).
        let size = phoneLayout ? CGSize(width: 44, height: 57) : CGSize(width: 34, height: 44), round = size.width * 0.15
        return Button { roll = id } label: {
            face()
                .frame(width: size.width, height: size.height)
                .rotationEffect(.degrees(turn))
                .foregroundStyle(Color.labCream.opacity(0.8))
                .background(Color.white.opacity(bare ? 0 : 0.06), in: RoundedRectangle(cornerRadius: round))
                .overlay(RoundedRectangle(cornerRadius: round).strokeBorder(on ? Color.labRed : .clear, lineWidth: 2))
                .scaleEffect(on ? phoneLayout ? 1.06 : 1.12 : 1)
                .overlay { if phoneLayout && !on { Self.cardGround.opacity(0.3) } }
                .opacity(on || phoneLayout ? 1 : 0.7)
                .animation(.labChoice, value: on)
        }
        .buttonStyle(.plain)
        .id(id)
        .accessibilityLabel(id.isEmpty ? String(localized: "无胶卷") : model.rollTitle(id))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The last shot: back to the library on a tap, open or delete it on a long press.
    var lastShotButton: some View {
        ZStack {
            if let lastPicture {
                WallPicture(picture: lastPicture, side: 48)
            } else {
                EmptyFilmMark()
            }
            if pending > 0 { ProgressView().tint(.white) }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .rotationEffect(.degrees(turn))
        .overlay(alignment: .topTrailing) {
            if shot > 0 {
                Text("\(shot)")
                    .font(.system(.caption2, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.labRed, in: Capsule())
                    .offset(x: 6, y: -6)
            }
        }
        .overlay(alignment: .bottom) {
            if model.developPending > 0 {
                Text(String(localized: "冲洗中 \(model.developPending)"))
                    .font(.system(.caption2, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.labCream, in: Capsule())
                    .fixedSize()
                    .offset(y: 14)
            }
        }
        .contentShape(Rectangle())
        // Back to the library, shot or not (the tab bar's camera returns to 底片).
        .onTapGesture { leave() }
        // Long press: the last shot in the library — open it in the editor, or delete it.
        .contextMenu {
            if let latest = latestShot {
                Button {
                    leave()
                    Task { @MainActor in await model.openLibraryPhoto(latest.id) }
                } label: { Label(String(localized: "打开编辑"), systemImage: "slider.horizontal.3") }
                if lastPicture != nil {         // the corner shows it: an older shot is not deleted unseen
                    Button(role: .destructive) { deletingLast = true } label: { Label(String(localized: "删除刚拍的这张"), systemImage: "trash") }
                }
            }
            Button { leave() } label: { Label(String(localized: "回到图库"), systemImage: "photo.stack") }
        }
        .confirmationDialog(String(localized: "删除刚拍的这张？"), isPresented: $deletingLast, titleVisibility: .visible) {
            Button(String(localized: "删除"), role: .destructive) {
                if let latest = latestShot {
                    model.trashPhotos([latest.id])
                    if shot > 0 { shot -= 1 }
                }
            }
        } message: {
            Text(String(localized: "这张会移到底片的“最近删除”，\(ViewModel.trashKeepDays) 天内可以恢复；已经存进“照片”或冲洗好的成片不受影响。"))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(model.developPending > 0 ? String(localized: "回到照片墙，冲洗中 \(model.developPending) 张") : String(localized: "回到照片墙"))
    }

    /// Tap = a photo; in 视频模式 (实验性功能) tap = start / stop recording (a red disc, a red square while recording).
    var shutterButton: some View {
        Button(action: pressShutter) {
            ZStack {
                Circle().stroke(Color.labCream, lineWidth: 4).frame(width: 76, height: 76)
                if recordingSince != nil {
                    RoundedRectangle(cornerRadius: 8).fill(Color.red).frame(width: 30, height: 30)
                } else if videoMode {
                    Circle().fill(Color.red).frame(width: 62, height: 62)
                } else {
                    ShutterDisc(gate: camera.gate, film: !noFilm, blink: blink, delay: delay, counting: countdown != nil, turn: turn)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .overlay(alignment: .top) {
            if let since = recordingSince {
                TimelineView(.periodic(from: since, by: 1)) { t in
                    let s = Int(t.date.timeIntervalSince(since))
                    Text(String(format: "%d:%02d", s / 60, s % 60))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.red, in: Capsule())
                }
                .fixedSize()
                .offset(y: -30)
            } else if let videoNote {
                Text(videoNote)
                    .font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: Capsule())
                    .fixedSize()
                    .offset(y: -30)
                    .transition(.opacity)
            }
        }
        .animation(.labChoice, value: videoMode)
        .animation(.labChoice, value: recordingSince)
        .accessibilityLabel(videoMode ? (recordingSince == nil ? String(localized: "开始录像") : String(localized: "停止录像")) : countdown != nil ? String(localized: "取消定时") : String(localized: "拍摄"))
        .accessibilityValue(!videoMode && delay > 0 ? String(localized: "定时 \(delay) 秒") : "")
    }

    func pressShutter() {
        guard ready else { return }
        if videoMode { recordingSince == nil ? startVideo() : stopVideo() }
        else if countdown != nil { stopCountdown() }
        else if delay > 0 { startCountdown() }
        else { shoot() }
    }

    /// 定时拍摄: a number a second over the picture, then the shot; a second press stops it.
    func startCountdown() {
        guard !camera.gate.busy else { return }
        countdownTask = Task {
            for left in stride(from: delay, to: 0, by: -1) {
                withAnimation(.labRoom) { countdown = left }
                camera.blinkLight()
                if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                AccessibilityNotification.Announcement("\(left)").post()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            stopCountdown()
            shoot()
        }
    }

    func stopCountdown() {
        countdownTask?.cancel()
        withAnimation(.labChoice) { countdown = nil }
    }

    /// The two cameras, and 视频 with 实验性功能 on, as Camera's mode row; locked while recording.
    func modeSwitch(vertical: Bool = false) -> some View {
        func video(_ on: Bool) -> () -> Void {
            {
                if haptics { UISelectionFeedbackGenerator().selectionChanged() }
                withAnimation(.labRoom) { videoMode = on }
            }
        }
        var items = [(title: experimental ? String(localized: "照片") : String(localized: "普通相机"), on: !videoMode, pick: video(false))]
        if experimental { items.append((String(localized: "视频"), videoMode, video(true))) }
        if Older.hasFilmCamera { items.append((String(localized: "胶片相机"), false, openRoll)) }
        let one = items.count < 2       // nothing to choose: its room stays, the rows are measured with it
        return CameraModeRow(items: items, vertical: vertical)
            .disabled(recordingSince != nil || one)
            .opacity(one ? 0 : recordingSince != nil ? 0.35 : 1)
            .unheard(one)
    }

    func startVideo() {
        recordingSince = Date()
        if haptics { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        let settings = videoSettings, finder = finder
        let look = settings.take == .later ? model.rollRecipe(roll, paper: rollPaper) : nil
        Task {
            let turn = await camera.recordingTurn()
            guard recordingSince != nil else { return }      // stopped again already
            if let look {
                guard let made = model.newClip(look, settings, turn: turn, ev: Double(finder.exposureShown)) else { stopVideo(); return }      // the phone is full
                clip = made.id
                Self.recorder.start(to: made.url, settings: settings, turn: turn, look: nil) { finder.exposureShown }
            } else {
                // The film's colours only when the viewfinder shows them (a roll loaded and 胶片预览 on).
                Self.recorder.start(to: .temporaryDirectory.appending(path: "film-\(UUID().uuidString).mov"), settings: settings, turn: turn,
                                    look: settings.take == .live ? finder.recordingLook() : nil, exposure: nil)
            }
        }
    }

    func stopVideo() {
        recordingSince = nil
        let task = UIApplication.shared.beginBackgroundTask(withName: "video")      // the app may be on its way out
        Task {
            let made = await Self.recorder.finish(), note: String
            if let id = clip {
                clip = nil
                model.endClip(id, made)
                note = made != nil ? String(localized: "原片录好了，回底片页冲洗") : String(localized: "视频没有录下来")
            } else {
                var saved = false
                if let made { saved = await FilmVideoRecorder.saveToPhotos(made.url); try? FileManager.default.removeItem(at: made.url) }
                note = saved ? String(localized: "视频已存到“照片”") : made != nil ? String(localized: "没能存进“照片”，请检查权限和空间") : String(localized: "视频没有录下来")
            }
            UIApplication.shared.endBackgroundTask(task)
            withAnimation { videoNote = note }
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation { videoNote = nil }
        }
    }

    var flipButton: some View {
        Button {
            // As Camera: the last picture held and blurred turns away, the other camera's turns in, and the live
            // picture comes back as the blur clears (a hard cut showed the lens swap: a black or sideways frame).
            guard !flipping, !turningFrame else { return }
            flipping = true
            finder.beginTurn()
            let swap = {
                var still = Transaction(); still.disablesAnimations = true
                withTransaction(still) { flipAngle = -90; front.toggle() }
                if front, let f = camera.frontLens { frontZoom = 1; camera.use(f.device) }
                else { lens = nil; aim(focal, hold: false) }      // back to the back camera at the focal length it had
                withAnimation(.easeOut(duration: reduceMotion ? 0 : 0.2)) { flipAngle = 0 }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))      // the new lens's first frames are in
                    finder.endTurn()
                    try? await Task.sleep(for: .milliseconds(300))      // the blur clearing (`clearing`)
                    flipping = false
                }
            }
            if reduceMotion { swap() } else { withAnimation(.easeIn(duration: 0.16)) { flipAngle = 90 } completion: { swap() } }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(.body, weight: .semibold))
                .rotationEffect(.degrees(turn))
                .foregroundStyle(Color.labCream)
                .frame(width: 48, height: 48)
                .background(Color.white.opacity(bare ? 0 : 0.14), in: Circle())   // flat, as Camera's: no glass
        }
        .buttonStyle(.plain)
        .disabled(camera.frontLens == nil || recordingSince != nil)      // the other camera's frames do not fit the file under way
        .opacity(recordingSince != nil ? 0.35 : 1)
        .accessibilityLabel(String(localized: "切换前后摄像头"))
    }

    func cycleFlash() {
        let all = CameraController.Flash.allCases
        let i = all.firstIndex { $0.rawValue == flash } ?? 0
        flash = all[(i + 1) % all.count].rawValue
    }

    func shutterText(_ s: Double) -> String {
        guard s > 0 else { return "" }
        return s >= 0.5 ? String(format: "%.1f s", s) : "1/\(Int((1 / s).rounded())) s"
    }
}

extension CameraView {
    // MARK: the phone's settings card

    /// The phone's layout opens the manual controls as Camera opens a setting (the owner's screenshots, 2026-12-12): a
    /// glass card takes the place of the controls under the picture and the shutter moves onto the picture's foot.
    var phoneLayout: Bool { !bare && !sideways && !fullScreen }
    /// Every second-level panel (the menu, a control's card, the roll shelf) rises from the bottom in the controls'
    /// place, the shutter and the focal stops moving up onto the picture's foot — as Camera (the owner, 2026-12-13:
    /// nothing rising inside the viewfinder any more).
    var cardOpen: Bool { phoneLayout && (pro || paramRow || shelfOpen) }

    /// A control as the card's ruler sees it: the value, its range, a tick and a long tick.
    func proRuler(_ c: ProControl) -> (Binding<Double>, ClosedRange<Double>, Double, Double, CGFloat) {
        switch c {
        case .exposure:
            (Binding(get: { Double(meter.bias) }, set: { meter.bias = Float($0); camera.setBias(Float($0)) }),
             Double(max(status.minBias, -3))...Double(min(status.maxBias, 3)), 1.0 / 3, 1, 14)
        case .shutter:
            (Binding(get: { log2(max(meter.shutter, 1e-6)) },
                     set: { v in meter.shutter = pow(2, v); camera.setManual(shutter: pow(2, v), iso: nil) }),
             log2(status.minShutter)...log2(max(status.maxShutter, status.minShutter * 2)), 1.0 / 3, 1, 14)
        case .iso:
            (Binding(get: { log2(Double(max(meter.iso, 1))) },
                     set: { v in meter.iso = Float(pow(2, v)); camera.setManual(shutter: nil, iso: Float(pow(2, v))) }),
             log2(Double(status.minISO))...log2(Double(max(status.maxISO, status.minISO * 2))), 1.0 / 3, 1, 14)
        case .white:
            (Binding(get: { Double(meter.temperature) },
                     set: { v in meter.temperature = Float(v); camera.setTemperature(Float(v)) }),
             2500...9000, 100, 1000, 8)
        }
    }

    /// What the card's big figure reads: Camera's "0.0" / "-0.7" for the exposure, else the control's value.
    func cardValue(_ c: ProControl) -> String {
        c == .exposure ? String(format: "%.1f", abs(meter.bias) < 0.05 ? 0 : meter.bias)
                       : proValue(c).replacingOccurrences(of: "ISO ", with: "")
    }

    /// Back to automatic (or the exposure back to 0): Camera's ↺, shown once the control has been moved.
    func cardReset(_ c: ProControl) -> (() -> Void)? {
        if let auto = proAuto(c) { return auto }
        if c == .exposure, abs(meter.bias) >= 0.05 { return { meter.bias = 0; camera.setBias(0) } }
        return nil
    }

    func cardIcon(_ c: ProControl) -> some View {
        Group {
            switch c {
            case .exposure: Image(systemName: "plusminus")
            case .shutter: Image(systemName: "stopwatch")
            case .iso: Text("ISO").font(.system(.caption2, weight: .bold))
            case .white: Image(systemName: "thermometer.medium")
            }
        }
        .font(.system(.title3, weight: .medium))
    }

    func closePanel() { withAnimation(Self.stripMotion) { paramRow = false; shelfOpen = false } }

    static let cardGround = Color(white: 0.125)

    /// A card under the picture (Camera's settings card, the owner's recording, 2026-12-12), laid over the controls (`controlRows`): the
    /// manual controls, or the rolls. Closed, it waits under the screen's edge.
    func card(open: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        RisingCard(open: open, close: closePanel, content: VStack(spacing: 0) {
            Capsule().fill(Color.white.opacity(0.35)).frame(width: 36, height: 5).frame(height: 12).accessibilityHidden(true)
            content().padding(.bottom, homeStrip ? -8 : 10)
        }
        .foregroundStyle(Color.labCream)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
        .frame(height: cardHeight)
        // Looks as the system's glass does over black, which is all there is behind it: glass was worked out anew for every frame it moved.
        .background {
            let shape = RoundedRectangle(cornerRadius: 44, style: .continuous)
            shape.fill(Self.cardGround)
                .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.06), .white.opacity(0.12)], startPoint: .top, endPoint: .bottom), lineWidth: 0.7) }
                .padding(.bottom, homeStrip ? -34 : 0)      // on behind the home indicator
        }
        .padding(.horizontal, 8))
        .frame(height: cardHeight)
        .allowsHitTesting(open)
        .accessibilityHidden(!open)
    }

    /// The chosen control's name and value, its ruler, and the four side by side with theirs: no second page to go to and back from.
    var paramCard: some View {
        VStack(spacing: 0) {
            Live {
                let reset = cardReset(proControl)
                ZStack {
                    Text(cardValue(proControl))
                        .font(.system(.title2, design: .monospaced, weight: .medium))
                        .foregroundStyle(reset != nil ? Color.labRed : Color.labCream)
                        .contentTransition(.numericText())
                        .accessibilityHidden(true)           // the ruler says it
                    HStack(spacing: 0) {
                        Text(tr(proControl.rawValue)).font(.system(.headline)).accessibilityHidden(true)
                        Spacer()
                        if let reset {
                            Button(action: reset) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(.body, weight: .semibold))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "恢复自动"))
                            .transition(.opacity)
                        }
                        cardCloseButton
                    }
                    .padding(.leading, 6)
                }
                .lineLimit(1)
                .frame(height: 44)
                .animation(.labChoice, value: adjustManual)
            }
            Spacer(minLength: 0)
            Live {
                let r = proRuler(proControl)
                TickScrubber(value: r.0, range: r.1, tick: r.2, major: r.3, spacing: r.4, height: 48, feedback: haptics)
                    .accessibilityLabel(tr(proControl.rawValue))
                    .accessibilityValue(cardValue(proControl))
                    .id(proControl)
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 0) {
                ForEach(ProControl.allCases, id: \.self) { c in
                    Live {
                        let on = proControl == c, manual = cardReset(c) != nil
                        Button { withAnimation(.labChoice) { proControl = c } } label: {
                            VStack(spacing: 4) {
                                cardIcon(c)
                                    .foregroundStyle(on ? Color.black : manual ? Color.labRed : Color.labCream)
                                    .frame(width: 44, height: 44)
                                    .background(on ? manual ? Color.labRed : Color.labCream : Color.white.opacity(0.12), in: Circle())
                                Text(cardValue(c))
                                    .font(.system(.caption, design: .monospaced, weight: on ? .semibold : .regular))
                                    .foregroundStyle(manual ? Color.labRed : on ? Color.labCream : Color.labDim)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tr(c.rawValue))
                        .accessibilityValue(cardValue(c))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }

    /// Besides the pull (`RisingCard`): one clear button, in the same place on both cards.
    private var cardCloseButton: some View {
        Button(action: closePanel) {
            Image(systemName: "chevron.down")
                .font(.system(.footnote, weight: .bold))
                .frame(width: 32, height: 32)
                .background(Color.white.opacity(0.14), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "收起"))
    }
}
