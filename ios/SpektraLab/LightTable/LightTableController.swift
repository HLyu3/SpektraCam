//  LightTableController.swift — the light table's intents, and what is shown between them.
//
//  The one thing a page talks to (RFC-045, "Module boundary"). The designed controls — not part of
//  this round — call the intents below; nothing here draws a control or decides a gesture. What it
//  owns:
//
//  - **The table** (`LightTableModel`): which frames lie on it, where, in what pile; and the view
//    onto it (`LightTableViewport`).
//  - **What is shown between where things were and where they are to be** (`LightTableShown`, the
//    website's `animate`): a film eases to its place and angle, fades onto the light once its
//    picture is on the GPU and off it when it is taken away, rises under a finger. The zoom eases
//    over 260 ms. The lamp's gloss follows an eye that drifts for 20 s after the last touch and then
//    rests, so an idle table draws nothing (the website's loop, `frame`). Reduce Motion: every step
//    lands at once and the eye does not drift.
//  - **The pictures** (`LightTableTextures`): which film needs which size, from where it is and
//    how large it is shown — and, where nothing large enough of a film is kept, one job for it asked of
//    whoever keeps the renders (`wantsFull`; the Mac's `MacRenderCache`), the film wearing the develop
//    ring meanwhile (`making`), and let go of when the film comes off or the table closes (`letsGo`).
//  - **What is kept** (`LightTableStore`) and **the share picture** (`LightTableShare`).
//
//  Intents (RFC-045's list, and those a gesture needs between its start and end): `add`, `remove`,
//  `move`, `turn`, `turnQuarter`, `bringToTop`, `select`, `zoom(to:around:)`, `fit`, `loupe(at:)`,
//  `tidyUp`, `random`, `scatter`, `share`; `setTable(paper:portrait:)` (the table's size and which way it is
//  turned, the page's choice: the pad and the films glide there together, `TableGlide`); `beginHold`/`hold`/`endHold` (the view under fingers),
//  `beginCarry`/`carry`/`endCarry` (a film under them), `fingers(down:)`, `press`. None of them
//  needs a long press.
//
//  Main thread only. The view (`LightTableView`) calls `advance` before each picture and draws
//  only while something is still on its way, or while fingers are on the table (`needsFrames`): then
//  at the display's own rate, 120 Hz on a ProMotion screen.

import CoreGraphics
import CoreText
import Foundation
import Metal
import Observation
import QuartzCore
import UIKit

@MainActor
@Observable
final class LightTableController {
    // MARK: what a page reads

    var model = LightTableModel()
    var viewport = LightTableViewport()
    /// The film chosen: the one a turn or a removal from the page's controls applies to.
    var selected: UUID?
    /// The loupe is up (or on its way up).
    var loupeOn = false
    /// Where the loupe stands on the table (the finger), for the page's drawn loupe; nil when it is lifted.
    var loupeStand: CGPoint?
    /// The angle of the film being turned, as a person reads it, while it is turned (`showAngle`).
    var turningAngle: String?
    /// What was last said for a reader (`say`): a film placed, taken off, turned.
    var announcement = ""
    /// Points a millimetre on the screen the table is on, where it is known: a window in the
    /// `ActualSize` table, on its own screen. Nil on the host, and wherever 1:1 is not offered.
    var pointsPerMM: Double?
    /// The table at its real size (the window's Actual Size, 1:1): `pointsPerMM` points a millimetre,
    /// kept through a window's resize and a turn; a pinch, Fit, a double tap, a zoom to a film or a
    /// change of the table's size leaves it.
    var isActualSize = false

    // MARK: what the table keeps between pictures

    @ObservationIgnored var shown: [UUID: LightTableShown] = [:]
    /// The draw order: the pile, with films on their way off still in their places.
    @ObservationIgnored var drawn: [UUID] = []
    @ObservationIgnored var frames: [UUID: LibraryFrame] = [:]
    @ObservationIgnored var sources: [UUID: LightTableSource] = [:]
    /// Each film's full-size render kept on disk, where there is one (`fullRender`).
    @ObservationIgnored var fulls: [UUID: LightTableFullRef] = [:]
    @ObservationIgnored let bodySeed: Int
    @ObservationIgnored let store: LightTableStore
    @ObservationIgnored let renderer: LightTableRenderer?
    @ObservationIgnored private(set) var textures: LightTableTextures?
    @ObservationIgnored var reduce = UIAccessibility.isReduceMotionEnabled
    /// The screen's pixels a point.
    @ObservationIgnored private(set) var scale = 3.0
    @ObservationIgnored var dirty = true
    @ObservationIgnored var texturesStale = true
    @ObservationIgnored var last = CACurrentMediaTime()
    @ObservationIgnored var lastTouch = CACurrentMediaTime()
    @ObservationIgnored var sheen = SIMD3<Double>(0, 0, 0.075)
    @ObservationIgnored var sheenSet = false
    @ObservationIgnored var zoomTween: (from: Double, to: Double, t0: Double, at: CGPoint?)?
    /// A zoom that also carries a table point to the middle of the room (`zoomToFilm`): where the
    /// middle looked when it began, and where it is to look.
    @ObservationIgnored var zoomCarry: (from: CGPoint, to: CGPoint)?
    /// The view easing back within its limits after fingers let go of it past them (the rubber
    /// band's way back): where it began, and where it is going.
    @ObservationIgnored var viewTween: (zoom: Double, cx: Double, cy: Double, to: LightTableViewport, t0: Double)?
    /// The table changing size or turning (`setTable`, an Undo of it): under way, and the pad's half
    /// size drawn this moment.
    @ObservationIgnored var glide: TableGlide?
    @ObservationIgnored var drawnHalf: CGSize?
    /// The view gliding to its fit in a new shape (the host turned, `layout`): where it began,
    /// where it is going, on `TableGlide`'s spring.
    @ObservationIgnored var turnTween: (zoom: Double, cx: Double, cy: Double, to: LightTableViewport, t0: Double)?
    @ObservationIgnored var loupeA = 0.0
    /// Where the finger the loupe follows is, points; the lens sits clear of it (`loupePlace`).
    @ObservationIgnored var loupePoint = CGPoint.zero
    @ObservationIgnored var loupePlace = LightTableLoupePlace()
    @ObservationIgnored var memoryWatch: NSObjectProtocol?
    /// Asks the view for pictures again: something changed, or is on its way.
    @ObservationIgnored var onChange: (() -> Void)?

    // The renders kept for the frames (2026-10-24): set by whoever keeps them — the Mac's
    // `MacRenderCache.attach` — and nil elsewhere, where the table reads what the library has, as it did.

    /// A frame's full-size render kept on disk, where there is one.
    @ObservationIgnored var fullRender: ((LibraryFrame) -> LightTableFullRef?)?
    /// Whether a full-size render of a frame can be made at all (`FullView.hasMore`).
    @ObservationIgnored var canMakeFull: ((LibraryFrame) -> Bool)?
    /// Films on the table with nothing kept as large as they are shown: one job each, asked.
    @ObservationIgnored var wantsFull: ((Set<UUID>) -> Void)?
    /// Films that came off the table, or the table closed: their jobs that have not started go.
    @ObservationIgnored var letsGo: ((Set<UUID>) -> Void)?
    /// Before a contact sheet is drawn: the films it will read larger than anything kept of them are made,
    /// and waited for (`LightTableExport.run`).
    @ObservationIgnored var makesFullForExport: ((Set<UUID>) async -> Void)?
    /// The films whose picture is being made, and how far (0…1; below 0, waiting its turn): each drawn
    /// with the develop ring, as a developing tile is (`LightTableMetalView`).
    /// Observed (2026-10-24): the Mac's rail draws the same ring on its tiles.
    private(set) var making: [UUID: Double] = [:]
    /// Counts each time the films' pictures are read again from what is kept (a render landed, the library
    /// changed): the Mac's rail reads its tiles again.
    private(set) var picturesChanged = 0
    /// Mac (2026-10-24): the film the Click tool has picked up, following the pointer until a click puts it
    /// down (`pickUp`, `follow`, `putDown`); and where it lay when picked up, for Escape.
    var held: UUID?
    @ObservationIgnored var heldFrom: CGPoint?
    /// Mac: the lens is centred on the pointer (a mouse's loupe, the website's), not held clear of a finger.
    @ObservationIgnored var lensOnPointer = false
    /// This app: the backlight past SDR white (linear; 1 = upstream's). The page caps it at the screen's headroom.
    @ObservationIgnored var glow = 1.0 { didSet { kick() } }
    /// This app: films cover one another (opaque) rather than multiply like slides on the light; the page sets it.
    @ObservationIgnored var prints = false { didSet { kick() } }
    /// The eye's drift is off: a still picture (the snapshot harness), or Reduce Motion.
    @ObservationIgnored var still = false
    /// The desk under the pad on the screen: the app's black (the page), or the website's white
    /// (the harness's stills, held against the website's). The share picture is always white.
    @ObservationIgnored var darkDesk = true

    // A gesture under way: the view held by fingers, or a film carried by them (`turns`: two
    // fingers turned it; it is kept on the light only when they let go).
    @ObservationIgnored var fingers: LightTableFingers?
    @ObservationIgnored var carrying: (id: UUID, carry: LightTableCarry, turns: Bool)?
    /// Fingers are on the table: the view draws at the display's rate until they lift.
    @ObservationIgnored var fingersDown = false
    @ObservationIgnored var pressTimer: Task<Void, Never>?

    init(frames: [LibraryFrame], bodySeed: Int, store: LightTableStore, renderer: LightTableRenderer? = LightTableRenderer.shared) {
        self.bodySeed = bodySeed
        self.store = store
        self.renderer = renderer
        if let renderer {
            let t = LightTableTextures(renderer: renderer)
            t.onLoaded = { [weak self] in self?.texturesLanded() }
            textures = t
        }
        for f in frames { self.frames[f.id] = f }
        // What was kept, laid out again; a frame the library no longer has is left out.
        if let kept = store.load() {
            // at the size and the way up it was kept: a file from before there were sizes is A4
            model = kept.model(portrait: kept.portrait) { [frames = self.frames] id in
                frames[id].map { LightTableFrames.size(of: $0, bodySeed: bodySeed) }
            }
            for it in model.pile { shown[it.id] = .placed(it, kept: true) }
            drawn = model.order
        } else {
            // A new table: A4, portrait, as the host is held (design/lighttable). From here on its
            // size and its way up are the person's (`setTable`).
            model.orient(portrait: true)
        }
        refreshSources()
        textures?.onAsks = { [weak self] ids in self?.lacking(ids) }
        watchMemory()
    }

    /// A memory warning, from UIKit or from the scheduler's own reading (`spkReleaseFullSize`).
    func watchMemory() {
        guard memoryWatch == nil else { return }
        memoryWatch = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil,
                                                             queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.memoryWarning() }
        }
    }
    @ObservationIgnored var pressureWatch: NSObjectProtocol?

    /// The table closed: what is kept is written now, every texture goes.
    func close() {
        store.saveNow(model)
        textures?.empty()
        renderer?.release()
        for id in shown.keys { shown[id]?.ready = false }
        texturesStale = true
        if let memoryWatch { NotificationCenter.default.removeObserver(memoryWatch) }
        if let pressureWatch { NotificationCenter.default.removeObserver(pressureWatch) }
        memoryWatch = nil
        pressureWatch = nil
        letsGo?(Set(model.items.map(\.id)))
    }

    /// The page in front again after `close` (a develop pushed over it and gone back from): the
    /// library read again, the memory watched again; the pictures are read again as they are drawn.
    func reopen(_ frames: [LibraryFrame]) {
        watchMemory()
        sync(frames)
    }

    /// The films out of view let go of their textures; those in view keep theirs — what is shown stays
    /// (2026-10-24; until then every texture went). The bytes let go of, for the log and the checks.
    @discardableResult
    func memoryWarning() -> Int {
        let freed = textures?.releaseHidden() ?? 0
        for id in shown.keys { shown[id]?.ready = textures?.texture(id) != nil }
        kick()
        return freed
    }

    /// How many films hold a texture now, and which are in view: what a memory warning keeps.
    var textureFilms: (count: Int, visible: Set<UUID>, held: Set<UUID>) {
        (textures?.entries.count ?? 0, textures?.visible ?? [], Set(textures?.entries.keys.map { $0 } ?? []))
    }
    /// Where each film's picture was last read from (`LightTableTextures.origin`), and its texture's long edge.
    func textureFacts(_ id: UUID) -> (from: String?, edge: Int?, width: Int?) {
        (textures?.readFrom[id], textures?.entries[id]?.edge, textures?.entries[id].map { max($0.texture.width, $0.texture.height) })
    }

    // MARK: the renders kept for the films

    /// Films with nothing kept as large as they are drawn: those on the table are asked for.
    func lacking(_ ids: Set<UUID>) {
        let on = ids.filter { model.item($0)?.on == true }
        if !on.isEmpty { wantsFull?(on) }
    }

    /// A film's picture is being made (and how far), or is no longer: its ring.
    func setMaking(_ next: [UUID: Double]) {
        guard next != making else { return }
        making = next
        kick()
    }

    /// A render landed or went: every film's picture is read again from what is kept now.
    func rendersChanged() {
        refreshSources()
        picturesChanged += 1
        changed(textures: true)
    }

    /// Where a film's picture is read from at `edge` pixels, by the table's own rule (`LightTableTextures.effective`:
    /// its kept develop, its full render kept, or what the frame gives meanwhile), and never a job asked: the
    /// Mac's rail draws its tiles from the same pictures as the table.
    func pictureSource(_ id: UUID, edge: Int) -> LightTableSource {
        guard let f = frames[id] else { return .none }
        let want = LightTableTextures.Want(id: id, source: sources[id] ?? .none, pixels: Double(edge), visible: true, aspect: 1,
                                           full: fulls[id], keptEdge: LightTableFrames.keptEdge(of: f), hasMore: canMakeFull?(f) ?? false)
        return LightTableTextures.effective(want, edge: edge).0
    }

    /// Where one film's picture is read from: what the library gives, and its full render kept.
    func read(_ id: UUID, _ f: LibraryFrame) {
        sources[id] = LightTableFrames.source(of: f, bodySeed: bodySeed)
        fulls[id] = fullRender?(f)
    }

    // MARK: the library

    /// The library as it is now: a frame it let go of drops off the table, and every film's size
    /// and picture is read again from its frame (a format changed, a develop landed).
    func sync(_ frames: [LibraryFrame]) {
        var next: [UUID: LibraryFrame] = [:]
        for f in frames { next[f.id] = f }
        for it in model.items where next[it.id] == nil {
            model.forget(it.id)
            shown[it.id] = nil
            drawn.removeAll { $0 == it.id }
            if selected == it.id { selected = nil }
        }
        for it in model.items {
            // Against the film's size as it lies too: a pinch (this app) resizes it without a new frame.
            guard let f = next[it.id] else { continue }
            let size = LightTableFrames.size(of: f, bodySeed: bodySeed)
            guard f != self.frames[it.id] || it.size != size else { continue }
            model.setSize(it.id, size)
        }
        self.frames = next
        refreshSources()
        picturesChanged += 1
        store.save(model)
        changed(textures: true)
    }

    func refreshSources() {
        sources = [:]
        fulls = [:]
        for it in model.items { if let f = frames[it.id] { read(it.id, f) } }
    }

    func frame(_ id: UUID) -> LibraryFrame? { frames[id] }

    // MARK: the view

    /// The view laid out: its size in points, the room the page's controls leave, its pixels a
    /// point (`measureStage`). The website turns its table to portrait in a tall window; on the host
    /// the view's shape never turns the table (the owner, 2026-10-19: "selection-based only"), the
    /// person does (`setTable`).
    ///
    /// **The view changing shape** (the host turned, 2026-10-19: "the table itself also rotates and
    /// zooms in / out accordingly"): what fingers held is let go of first — a carried film is set
    /// down where it is, a held view let go — so a turn in the middle of a gesture leaves nothing
    /// half done, and a table changing size glides to its end. Then the view starts at the scale it
    /// had, the same table point in its middle, and glides on `TableGlide`'s spring to its fit in
    /// the new shape (or to the zoom it had, within the new limits); at once under Reduce Motion. The
    /// loupe keeps looking at the table point it looked at.
    func layout(size: CGSize, inset: LightTableViewport.Insets, scale: Double) {
        self.scale = scale
        let reshaped = viewport.measured && size.width >= 1 && size.height >= 1
            && (abs(size.width - viewport.size.width) > 0.5 || abs(size.height - viewport.size.height) > 0.5)
        var before: LightTableViewport?
        var lens: CGPoint?
        if reshaped {
            letGoForTurn()
            before = viewport
            if loupeOn { lens = viewport.toWorld(loupePoint) }
        }
        if viewport.measure(size: size, inset: inset, half: drawnHalf ?? model.half) || !sheenSet {
            // At Actual Size the window's new shape changes what the view holds, not the scale.
            if isActualSize { holdActualSize() }
            if let before { beginTurnGlide(from: before) }
            if let lens { loupePoint = viewport.toScreen(lens); loupePlace.reset() }
            if !sheenSet {
                sheen = SIMD3(viewport.cx - size.width / viewport.s * 0.16, viewport.cy + size.height / viewport.s * 0.2, 0.075)
                sheenSet = true
            }
            changed(textures: true)
        }
    }

    @ObservationIgnored var leanBase: Double?

    @ObservationIgnored var leanTask: Task<Void, Never>?

    @ObservationIgnored var immersiveEnd: Task<Void, Never>?

    /// The immersive loupe (a long press): a lens most of the view wide, centred on the finger, the table round it
    /// dark; it follows the finger (`loupe(at:)`) and goes when the finger lifts.
    /// `keep`: the loupe tool is on, so when the finger lifts the small lens stays where the finger was.
    /// The big lens is up: the page shows nothing but the lens on black.
    var immersive = false

    @ObservationIgnored var lampTask: Task<Void, Never>?

    /// Told the film's new size when a resize ends (the page keeps it as the film's scale).
    @ObservationIgnored var onResized: ((UUID, CGSize) -> Void)?

    /// True while something is on its way, or the eye drifts: the view keeps drawing.
    var needsFrames = false

}
