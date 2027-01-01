//  LightTablePane.swift — 观片台: this app's page round upstream's light table (`LightTableController`,
//  `LightTableView`, `LightTableGestures`, all upstream's). Written for this app, after upstream's
//  `LightTablePane` (whose page is the Mac's now): top bar ‹ 观片台 ···, the table, a status line with
//  Undo for 6 s, and a row of actions — at rest 添加 · 放大镜 · 适合 · 纸张 · 方向; with a film chosen
//  转 90° · 拉近 · 拿走.

import SwiftUI
import UniformTypeIdentifiers
import ImageIO

struct LightTablePane: View {
    var model: ViewModel
    /// Laid down when the page opens (the wall's selection).
    var laying: [UUID] = []
    /// A tab of its own (`MainTabs`): no back button.
    var embedded = false
    /// Back, when the page is not presented (pushed by `MainTabs`); nil = dismiss.
    var close: (() -> Void)? = nil
    /// False while the page waits off screen (`MainTabs` keeps it built).
    var active = true
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var table: LightTableController?
    @State var tableClosed = false
    @State var exporting = false
    @State var loupeMode = false
    @State var adding = false
    @State var undo: Undo?
    /// The backlight past white, linear: 1 标准, 2 明亮, 4 最亮 (capped at what the screen can show).
    @AppStorage("SpektraLab.lightTableGlow") var glow = 2.0
    @AppStorage("SpektraLab.lightTableEDR") var edr = true
    @AppStorage("SpektraLab.lightTableLoupe") var loupeMag = 3.0
    @State var lampOn = true
    @State var showing = false
    @State var largeDevelops: LargeDevelops?
    /// The film tray: the library's photos not on the table, along the bottom, to tap or drag onto it.
    @State var trayOpen = false
    /// Films as the negative (default, the table's own scale) or at print size (a 5-inch print).
    @AppStorage(ViewModel.lightTablePrintKey) var printSize = false

    struct Undo: Equatable {
        var kept: LightTableModel
        var text: String
        var token = UUID()
    }

    var motion: Animation? { reduceMotion ? nil : .easeOut(duration: 0.18) }
    var count: Int { table?.model.order.count ?? 0 }

    var body: some View {
        let immersive = table?.immersive ?? false
        VStack(spacing: 0) {
            topBar.opacity(immersive ? 0 : 1)
            tableArea
            band.opacity(immersive ? 0 : 1)
        }
        .animation(.easeOut(duration: 0.2), value: immersive)
        // The tab bar is covered by `MainTabs` (black over it), not hidden: hiding it re-laid the page out under the
        // finger, which dropped the big lens a moment after it opened and left the table stuck until the finger lifted.
        .onChange(of: immersive) { _, on in model.lightTableImmersive = on }
        .libraryNote(model)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        // Open while shown; off screen the background develops stop at once (the engine is the editor's), the table
        // itself closes after 30 s (its textures) — coming back sooner finds it as it was.
        .task(id: active) {
            if active {
                open()
                // The large develops take the GPU: once the page has come to rest.
                try? await Task.sleep(for: .seconds(0.5))
                if !Task.isCancelled, let table { sharpen(table) }
                return
            }
            largeDevelops?.stop()
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled, !tableClosed { table?.close(); tableClosed = true }
        }
        .onDisappear { if !tableClosed { table?.close(); tableClosed = true }; largeDevelops?.stop() }
        .sheet(isPresented: $exporting) {
            LightTableExportSheet(model: model, table: table)
                .presentationDetents([.medium])
                .presentationBackground(Color.labInk)      // over the lit pad glass turns grey, and its grey notes with it
        }
        .onChange(of: glow) { _, _ in applyGlow() }
        .onChange(of: printSize) { _, on in
            guard let table else { return }
            table.sync(model.lightTableFrames)
            // The films changed size where they lay: spread them out again so they don't pile up.
            if count > 1 { arrange(String(localized: "随机摆放")) { $0.random() } }
        }
        .onChange(of: edr) { _, _ in applyGlow() }
        .onChange(of: loupeMag) { _, m in
            LightTable.mag = m
            if loupeMode, let t = table { t.loupe(at: t.loupeCentre) }      // redrawn at the new power
        }
        .onChange(of: model.library.map(\.id)) { _, _ in table?.sync(model.lightTableFrames) }
        // Shots developed or looks pasted meanwhile: their films are read again, and the large develops go on.
        .onChange(of: model.engineIdle) { _, idle in
            guard idle, active, let table else { return }
            table.sync(model.lightTableFrames)
            sharpen(table)
        }
        .fullScreenCover(isPresented: $showing) {
            LightTableSlideShow(model: model, ids: table?.model.order ?? [])
        }
        .sheet(isPresented: $adding) {
            LightTableAddSheet(model: model, onTable: Set(table?.model.order ?? []),
                               room: max(0, LightTable.films - count)) { layDown($0) }
        }
    }

    func open() {
        if let table {
            table.reopen(model.lightTableFrames)      // looks may have changed even within the 30 s it stays open
            tableClosed = false
            return
        }
        let c = LightTableController(frames: model.lightTableFrames, bodySeed: 0,
                                     store: LightTableStore(url: model.lightTableStoreURL))
        c.select(nil)
        let develops = LargeDevelops(model: model)
        develops.table = c
        largeDevelops = develops
        c.fullRender = { LightTableFullRead.ref($0) }
        c.canMakeFull = { _ in true }
        c.wantsFull = { develops.want($0) }
        c.onResized = { [model] id, size in model.setLightTableSize(id, size) }
        c.glow = lampGlow
        c.prints = true      // films cover what is under them (the owner: overlapping films occlude), at any size
        LightTable.mag = loupeMag
        table = c
        if !laying.isEmpty {
            // A moment after, so the view has its size and the free spots are its.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                layDown(laying)
            }
        }
    }

    /// The large develops (3072 px) made one at a time in the background and kept on disk: the table's films first, then
    /// the tray's newest, so a film dragged on is sharp as it lands (it was soft, then sharpened a moment later). Not the
    /// whole library: 3000 photos are half an hour of the GPU and 9 GB. The table and its loupe read them rather than
    /// the 900 px thumbnail.
    func sharpen(_ c: LightTableController) {
        let onTable = c.model.order
        largeDevelops?.want(ordered: onTable + model.library.lazy.map(\.id).filter { !onTable.contains($0) }.prefix(40))
    }

    // MARK: top bar

    var topBar: some View {
        HStack {
            if embedded {
                Text(String(localized: "观片台")).font(.system(.title, weight: .bold)).padding(.leading, 8)
                Spacer()
            } else {
                // A glass capsule naming where it goes (a bare chevron was small and hard to hit; no edge swipe — the
                // owner preferred a button that is easy to press).
                Button { if let close { close() } else { dismiss() } } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(.callout, weight: .semibold))
                        Text(String(localized: "底片")).font(.system(.subheadline, weight: .semibold)).lineLimit(1).fixedSize()
                    }
                    .foregroundStyle(Color.labCream)
                    .padding(.leading, 12).padding(.trailing, 16)
                    .frame(height: 44)
                    .labGlassInteractive(in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "返回底片"))
                Spacer()
                // Gives way to the loupe's powers where both do not fit.
                ViewThatFits(in: .horizontal) {
                    Text(String(localized: "观片台")).font(.headline).lineLimit(1).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(1)
                Spacer()
            }
            if loupeMode {
                HStack(spacing: 2) {
                    ForEach([2.0, 3.0, 5.0, 8.0], id: \.self) { m in
                        Button { loupeMag = m } label: {
                            Text("\(Int(m))×").font(.system(.caption, design: .monospaced, weight: .bold))
                                .foregroundStyle(loupeMag == m ? Color.black : Color.labCream)
                                .frame(width: 34, height: 28)
                                .background(loupeMag == m ? Color.labCream : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(loupeMag == m ? .isSelected : [])
                    }
                }
                .padding(2)
                .labGlass(in: Capsule())
            }
            Button { showing = true } label: {
                Image(systemName: "play.rectangle").font(.system(.callout, weight: .semibold)).frame(width: 40, height: 44)
            }
            .disabled(count == 0)
            .accessibilityLabel(String(localized: "幻灯"))
            Menu {
                // Short at the top level: the photos' size first (the thing most changed), the rest in submenus.
                Menu {
                    Picker(String(localized: "照片尺寸"), selection: $printSize) {
                        Text(String(localized: "底片实际尺寸")).tag(false)
                        Text(String(localized: "相片尺寸（5 寸）")).tag(true)
                    }
                    Button { resetSizes() } label: { Label(String(localized: "全部恢复原大小"), systemImage: "arrow.uturn.backward") }
                } label: { Label(String(localized: "照片尺寸"), systemImage: "photo") }
                Menu {
                    Toggle(isOn: $edr) { Label(String(localized: "EDR 背光"), systemImage: "sun.max") }
                    Picker(String(localized: "背光亮度"), selection: $glow) {
                        Text(String(localized: "标准")).tag(1.0)
                        Text(String(localized: "明亮")).tag(2.0)
                        Text(String(localized: "最亮")).tag(4.0)
                    }
                    .disabled(!edr)
                } label: { Label(String(localized: "背光"), systemImage: "sun.max") }
                Menu {
                    Picker(String(localized: "纸张"), selection: Binding(get: { table?.model.paper ?? .a4 }, set: { setTable(paper: $0) })) {
                        ForEach(LightTablePaper.allCases) { paper in
                            Text("\(paper.name)（\(Int(paper.size.width))×\(Int(paper.size.height)) mm）").tag(paper)
                        }
                    }
                    Button { setTable(portrait: !(table?.model.portrait ?? true)) } label: {
                        Label((table?.model.portrait ?? true) ? String(localized: "转成横向") : String(localized: "转成竖向"), systemImage: "rectangle.portrait.rotate")
                    }
                    Button { table?.fit() } label: { Label(String(localized: "适合屏幕"), systemImage: "arrow.down.right.and.arrow.up.left") }
                } label: { Label(String(localized: "灯箱"), systemImage: "rectangle.portrait") }
                Button { exporting = true } label: { Label(String(localized: "导出观片台…"), systemImage: "square.and.arrow.up") }
                    .disabled(count == 0)
                Divider()
                Group {
                Button { arrange(String(localized: "排整齐")) { $0.tidyUp($0.model.order) } } label: { Label(String(localized: "排整齐"), systemImage: "square.grid.3x3") }
                Button { arrange(String(localized: "随机摆放")) { $0.random() } } label: { Label(String(localized: "随机摆放"), systemImage: "shuffle") }
                Button { arrange(String(localized: "打乱")) { $0.scatter() } } label: { Label(String(localized: "打乱"), systemImage: "rectangle.on.rectangle.angled") }
                Divider()
                Button(role: .destructive) { arrange(String(localized: "全部拿走")) { $0.removeAll() } } label: { Label(String(localized: "全部拿走"), systemImage: "trash") }
                }
                .disabled(count == 0)
            } label: {
                Image(systemName: "ellipsis").font(.system(.body, weight: .semibold)).frame(width: 44, height: 44)
            }
            .accessibilityLabel(String(localized: "更多"))
        }
        .foregroundStyle(Color.labCream)
        .padding(.horizontal, 8)
        .padding(.top, 3)       // the folded Duo's screen has no inset at its top
    }

    // MARK: the table

    @ViewBuilder var tableArea: some View {
        if let table {
            ZStack(alignment: .top) {
                LightTableView(controller: table, inset: .init(top: 10, left: 10, bottom: 10, right: 10), asleep: !active) { view in
                    view.ringColor = LightTableMetalView.ringWhite
                    LightTableGestures.attach(to: view, loupeMode: { loupeMode })
                    // This app: with the loupe tool on, a long press is the immersive loupe (upstream has no long press).
                    // Off, a long press does nothing of its own (the owner: it magnified without the loupe chosen).
                    LongPressOpen.attach(to: view, enabled: { loupeMode }) { p in
                        if let p {
                            let opening = !LightTable.bigLens
                            if opening { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                            table.immersiveLoupe(at: p)
                            // The big lens leans in to 8× (the owner: the hold is for a close look). The table's own
                            // lean timer never fired here: this press cancels its gesture as it begins.
                            if opening { table.loupeLean(true, fromPress: true) }
                        } else {
                            table.loupeLean(false, fromPress: true)       // back to the loupe's own power on lifting
                            // With the loupe tool on, its lens stays where the finger lifted (it jumped to the middle).
                            table.immersiveLoupe(at: nil, keep: loupeMode)
                        }
                    }
                    view.describe = { id in (table.caption(id), "") }
                    view.activate = { id in
                        if table.selected == id { table.select(nil) } else { table.select(id); table.bringToTop(id) }
                    }
                    view.escape = { table.select(nil) }
                }
                .clipped()
                .dropDestination(for: String.self) { items, location in
                    let ids = items.compactMap(UUID.init(uuidString:))
                    guard !ids.isEmpty else { return false }
                    layDown(ids, at: table.viewport.toWorld(location))
                    return true
                }
                if table.model.order.isEmpty && !trayOpen {
                    Button { withAnimation(.snappy(duration: 0.25)) { trayOpen = true } } label: {
                        Label(String(localized: "从图库添加"), systemImage: "plus")
                            .font(.system(.subheadline, weight: .semibold))
                            .padding(.horizontal, 20).frame(height: 46)
                            .labGlassTint(.black.opacity(0.75), in: Capsule())     // clear glass on the lit pad: cream on light grey
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.labCream)
                    .frame(maxHeight: .infinity)
                }
                // A loupe standing on the film where the finger is, as on a real light table; the magnified view
                // is the lens held above it.
                if let p = table.loupeStand, !table.immersive {
                    let r = table.loupeFootRadius(power: loupeMag)
                    GeometryReader { _ in
                        LoupeModel(radius: r)
                            .frame(width: r * 2 + 24, height: r * 2 + 24)
                            .position(p)                             // standing on the film where the finger is
                            .allowsHitTesting(false)
                    }
                    .transition(.opacity)
                }
                if let angle = table.turningAngle {
                    Text(angle)
                        .font(.system(.footnote, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 11).frame(height: 28)
                        .labGlassNote(in: Capsule())
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                }
            }
            // The tray floats over the table's foot rather than taking room from it: resizing the Metal view on every
            // frame of the slide-in made opening it stutter.
            .overlay(alignment: .bottom) {
                if trayOpen && table.selected == nil && !table.immersive {
                    tray
                        .padding(.vertical, 6)
                        .labGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                }
            }
        } else {
            Color.clear
        }
    }

}
