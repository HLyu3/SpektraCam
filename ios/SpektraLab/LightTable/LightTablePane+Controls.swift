//  LightTablePane+Controls.swift — the status band with its 6 s Undo, the action tray, and what each control does.
//  Split out of LightTablePane.swift (2026-12-03).

import SwiftUI
import UniformTypeIdentifiers
import ImageIO

extension LightTablePane {
    // MARK: the band

    var band: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(status).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                if undo != nil {
                    Button(String(localized: "撤销")) { undoNow() }
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 10).frame(height: 26)
                        .labGlassInteractive(in: Capsule())
                }
            }
            .frame(height: 28)
            HStack(spacing: 10) {
                if let table, let id = table.selected {
                    action(String(localized: "转 90°"), "rotate.left") { table.turnQuarter(id) }
                    action(String(localized: "拉近"), "plus.magnifyingglass") { table.zoomToFilm(id) }
                    action(String(localized: "拿走"), "tray.and.arrow.up") {
                        let kept = table.snapshot(), name = table.caption(id)
                        table.remove(id)
                        offerUndo(kept, String(localized: "拿走了 · ") + name)
                    }
                    if model.lightTableScale(id) != 1 {
                        action(String(localized: "原大小"), "arrow.uturn.backward") { resetSizes([id]) }
                    } else {
                        action(String(localized: "完成"), "checkmark") { table.select(nil) }
                    }
                } else {
                    action(String(localized: "胶片托盘"), "tray", lit: trayOpen) {
                        if loupeMode { toggleLoupe() }
                        withAnimation(.snappy(duration: 0.25)) { trayOpen.toggle() }
                    }
                    action(lampOn ? String(localized: "关灯") : String(localized: "开灯"), lampOn ? "lightbulb.fill" : "lightbulb.slash", lit: !lampOn) { toggleLamp() }
                    action(String(localized: "放大镜"), "magnifyingglass", lit: loupeMode) { toggleLoupe() }
                }
            }
            // A phone's width at most: on a wide window (an iPad, an iPhone Duo open) the buttons stay buttons.
            .frame(maxWidth: LabLayout.columnWidth)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .foregroundStyle(Color.labCream)
    }

    /// The film tray: photos not on the table, newest first. A tap lays one in the middle; a drag lays it where it is
    /// dropped; the grid at the end picks several at once.
    var tray: some View {
        let onTable = Set(table?.model.order ?? [])
        let waiting = model.library.filter { !onTable.contains($0.id) }
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                if waiting.isEmpty {
                    Text(String(localized: "图库里的照片都在台上了")).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
                }
                ForEach(waiting) { photo in
                    Image(uiImage: photo.thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 58, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .contentShape(Rectangle())
                        .onTapGesture { layDown([photo.id]) }
                        .draggable(photo.id.uuidString) {
                            Image(uiImage: photo.thumbnail).resizable().scaledToFit().frame(width: 90)
                        }
                        .accessibilityLabel(String(localized: "放上台：\(model.filmName(for: photo.recipe.filmID))"))
                }
                Button { adding = true } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(.subheadline, weight: .semibold))
                        .frame(width: 44, height: 58)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "多选添加"))
            }
            .padding(.horizontal, 4)
        }
        .frame(height: 62)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    func action(_ title: String, _ symbol: String, lit: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { actionLabel(title, symbol, lit: lit) }.buttonStyle(.plain)
    }

    func actionLabel(_ title: String, _ symbol: String?, lit: Bool = false) -> some View {
        VStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(.body, weight: .medium)) }
            else { Text(title).font(.system(.subheadline, weight: .bold)) }
            Text(symbol == nil ? String(localized: "纸张") : title).font(.system(.caption2, weight: .medium))
        }
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(lit ? Color.labRed.opacity(0.35) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    var status: String {
        guard let t = table else { return "" }
        if let undo { return undo.text }
        if loupeMode { return String(localized: "放大镜 · \(Int(loupeMag))× · 手指按哪里看哪里，按住不动凑近") }
        if trayOpen && t.selected == nil { return String(localized: "点一下放到中间，或者拖到台上") }
        if !lampOn { return String(localized: "灯关着") }
        let n = t.model.order.count
        if let id = t.selected, let it = t.model.item(id) {
            let l = it.lying
            return "\(t.caption(id)) · \(LightTable.mm(l.width)) × \(LightTable.mm(l.height)) mm"
        }
        let paper = t.model.paper.name + (t.model.portrait ? "" : String(localized: " · 横向"))
        if n == 0 { return paper }
        if t.viewport.isZoomed { return String(localized: "\(n) 张 · \(String(format: "%.1f", t.viewport.zoom))×") }
        return String(localized: "\(n) 张 · \(paper)")
    }

    // MARK: what the controls do

    /// The chosen backlight, no brighter than this screen can go past white.
    /// The lamp's level now: off is an unlit diffuser.
    var lampGlow: Double { lampOn ? (edr ? Self.glow(glow) : 1) : 0.16 }

    func applyGlow() { table?.glow = lampGlow }

    func toggleLamp() {
        lampOn.toggle()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let target = lampGlow
        // On, the tube strikes past where it settles: a third over, and at least a little past SDR white.
        table?.setLamp(on: lampOn, glow: target,
                       peak: min(max(target * 1.35, 1.6), max(Double(UIScreen.main.potentialEDRHeadroom), 1)))
    }

    static func glow(_ level: Double) -> Double { max(1, min(level, Double(UIScreen.main.potentialEDRHeadroom))) }

    func arrange(_ text: String, _ run: (LightTableController) -> Void) {
        guard let table, count > 0 else { return }
        let kept = table.snapshot(), n = count
        if loupeMode { toggleLoupe() }
        run(table)
        offerUndo(kept, String(localized: "\(text) · \(n) 张"))
    }

    func setTable(paper: LightTablePaper? = nil, portrait: Bool? = nil) {
        guard let table else { return }
        let kept = table.snapshot()
        if loupeMode { toggleLoupe() }
        guard table.setTable(paper: paper ?? table.model.paper, portrait: portrait ?? table.model.portrait) else { return }
        if count > 0 { offerUndo(kept, table.model.paper.name + (table.model.portrait ? String(localized: " · 竖向") : String(localized: " · 横向"))) }
    }

    /// Films back to their size before a pinch: these, or all.
    func resetSizes(_ ids: [UUID]? = nil) {
        model.resetLightTableScales(ids)
        table?.sync(model.lightTableFrames)
    }

    func toggleLoupe() {
        guard let table else { return }
        loupeMode.toggle()
        if loupeMode {
            table.select(nil)
            table.loupe(at: CGPoint(x: table.viewport.size.width / 2, y: table.viewport.size.height / 2))
        } else {
            table.loupe(at: nil)
        }
    }

    func offerUndo(_ kept: LightTableModel, _ text: String) {
        let next = Undo(kept: kept, text: text)
        withAnimation(motion) { undo = next }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            if undo?.token == next.token { withAnimation(motion) { undo = nil } }
        }
    }

    func undoNow() {
        guard let table, let undo else { return }
        table.restore(undo.kept)
        withAnimation(motion) { self.undo = nil }
    }

    func layDown(_ ids: [UUID]) {
        guard let table else { return }
        undo = nil
        table.add(ids.filter { !table.model.order.contains($0) })
        table.select(nil)
    }
}
