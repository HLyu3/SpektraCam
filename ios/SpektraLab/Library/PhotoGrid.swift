//  PhotoGrid.swift — the wall of 底片 and 系统相册: one unbroken plane of photos, pinched as in Photos.
//
//  Where everything lies is `WallLattice`'s; this puts a tile wherever a photo shows, moves the lattice with the fingers and,
//  frame by frame, on to its rest. UIKit, and not a collection view: while the wall is zoomed a photo stands in two places,
//  in the arrangement that goes and in the one that comes. Each arrangement's tiles lie on a plane as they do at rest, and only
//  the planes are moved: five hundred tiles given another size in every frame are more than a frame has time for.

import Photos
import SwiftUI
import UIKit

/// The photos of a wall, in its order.
enum WallPhotos {
    case kept([LibraryPhoto])
    case album(PHFetchResult<PHAsset>, PHCachingImageManager)

    var count: Int {
        switch self {
        case .kept(let photos): photos.count
        case .album(let assets, _): assets.count
        }
    }

    func isSame(as other: WallPhotos) -> Bool {
        switch (self, other) {
        case (.kept(let a), .kept(let b)): a.count == b.count && a.indices.allSatisfy { a[$0].id == b[$0].id }
        case (.album(let a, _), .album(let b, _)): a === b
        default: false
        }
    }

    /// Where the photos of an earlier wall are in this one.
    func places(from old: WallPhotos) -> (Int) -> Int? {
        switch (self, old) {
        case (.kept(let now), .kept(let then)):
            let at = Dictionary(now.indices.map { (now[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
            return { at[then[$0].id] }
        case (.album(let now, _), .album(let then, _)):
            return { let i = now.index(of: then.object(at: $0)); return i == NSNotFound ? nil : i }
        default:
            return { _ in nil }
        }
    }
}

struct PhotoGrid: UIViewControllerRepresentable {
    /// Tiles a row on a phone, at each stop of the pinch.
    static let levels = [1, 3, 5, 15]

    /// What stands above the photos and scrolls with them.
    let header: AnyView
    let photos: WallPhotos
    @Binding var level: Int
    /// How much of the window's foot the page's buttons take.
    let foot: CGFloat
    /// What a photo's tile shows at a level.
    let face: (Int, Int) -> TileFace
    /// A sharper picture than the library's own, for a tile larger than that.
    var large: ((Int) async -> UIImage?)?
    /// What VoiceOver says of it.
    let words: (Int) -> (label: String, value: String)
    /// The section a photo stands in, its month where `months`, else its day or film: the same for all of one, which are side by side.
    let section: (_ photo: Int, _ months: Bool) -> AnyHashable
    let heading: (_ photo: Int, _ months: Bool) -> String
    /// Sections say how many photos they have.
    var counted = true
    /// The names of sections stand in the wall at every level, not only the months at the last one.
    var named = false
    /// The photo the editor has closed on, on its way back to its tile.
    var closed: ClosedPhoto?
    /// The wall goes to this photo when `turn` is another than last time.
    var going: (photo: Int, turn: Int)?
    let tap: (Int) -> Void
    /// The page a tap opens instead, out of the photo's tile.
    var viewer: ((OpenedPhoto) -> AnyView)?
    /// The long press's menu, and where in the window the photo's tile is.
    var menu: (_ photo: Int, _ frame: CGRect) -> UIMenu? = { _, _ in nil }
    /// Slide to select: from the photo the finger came down on to the one it is on.
    var slide: ((_ from: Int, _ to: Int, _ begins: Bool) -> Void)?

    func makeUIViewController(context: Context) -> PhotoGridController { PhotoGridController(self) }
    func updateUIViewController(_ controller: PhotoGridController, context: Context) { controller.update(self, context) }
}

final class PhotoGridController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {
    var grid: PhotoGrid
    let scroll = UIScrollView()
    let header = UIHostingController(rootView: AnyView(EmptyView()))
    /// The photos; cut off at the header's foot, for a wall that is zoomed can reach above it.
    let ground = Ground()
    let names = UIView()

    var lattice = WallLattice()
    /// Where the wall stands, or comes to stand: one of `PhotoGrid.levels`.
    var level: Int
    /// The planes and the tiles on them that wait for a photo, by tiles a row.
    var planes: [Int: UIView] = [:], spare: [Int: [PhotoTile]] = [:]
    var tiles: [PhotoTile.Key: PhotoTile] = [:]
    /// Counts the layouts: a tile that had no place in the last one is taken away.
    var pass = 0
    /// The photos laid out for, at rest.
    var laid = 0..<0
    /// Tiles laid out now come in with an animation.
    var animated = false
    /// Several changes at once: laid out after the last.
    var changing = false
    /// The library's pictures of which copies are being made, by so many jobs, and those of photos that will soon be seen.
    var making: Set<ObjectIdentifier> = [], jobs = 0, ahead: ArraySlice<WallCopies.Wanted> = []
    /// The small copies made ahead, and round which photo.
    var stocking: Task<Void, Never>?, stocked = 0

    let pinch = UIPinchGestureRecognizer(), slide = UIPanGestureRecognizer(), tap = UITapGestureRecognizer()
    /// Runs while the wall is zoomed, until it is at rest again.
    var link: CADisplayLink?
    var ticked: CFTimeInterval = 0, released: CFTimeInterval = 0
    /// The middle of the pinch, on the page, its scale when that was read, and when.
    var fingers: CGPoint?, scale: CGFloat = 1, moved: CFTimeInterval = 0
    /// While the wall is zoomed the header's foot goes no further up than this place on the page: where it was when the pinch
    /// began. The fingers off, it goes on to its place at rest.
    var floor: CGFloat = 0, floorSpeed: CGFloat = 0
    /// Where the page stood, and how high its window was when the wall was last laid out anew.
    var offset: CGFloat = 0, height: CGFloat = 0
    /// An album's photos one a row (`WallLattice.whole`), once they are measured.
    var albumShapes: [CGFloat]?, measuring: Task<Void, Never>?

    /// Slide selection: where the finger came down, on the page; its photo, and the one the finger has reached.
    var start = CGPoint.zero, run: (from: Int, to: Int)?
    var edgeLink: CADisplayLink?

    var plates: [Int: NamePlate] = [:], sparePlates: [NamePlate] = [], pinned: NamePlate?
    var titles: [SectionKey: WallName] = [:]
    struct SectionKey: Hashable { let months: Bool, section: AnyHashable }

    init(_ grid: PhotoGrid) {
        self.grid = grid
        level = grid.level
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.contentInsetAdjustmentBehavior = .always
        scroll.alwaysBounceVertical = true
        scroll.indicatorStyle = .white
        scroll.delegate = self
        view.addSubview(scroll)

        ground.clipsToBounds = true
        ground.inOrder = { [unowned self] in tiles.values.filter { $0.key.columns == lattice.columns }.sorted { $0.key.photo < $1.key.photo } }
        names.isUserInteractionEnabled = false
        addChild(header)
        header.safeAreaRegions = []
        header.view.backgroundColor = .clear
        for part in [ground, header.view!, names] { scroll.addSubview(part) }
        header.didMove(toParent: self)

        pinch.addTarget(self, action: #selector(pinched))
        slide.addTarget(self, action: #selector(slid))
        slide.maximumNumberOfTouches = 1
        tap.addTarget(self, action: #selector(tapped))
        for touch in [pinch, slide, tap] { touch.delegate = self; scroll.addGestureRecognizer(touch) }
        ground.addInteraction(UIContextMenuInteraction(delegate: self))

        // The system takes the copies when the app is left.
        NotificationCenter.default.addObserver(self, selector: #selector(stock), name: UIApplication.willEnterForegroundNotification, object: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitDisplayScale.self]) { (me: PhotoGridController, _) in
            for tile in me.tiles.values { me.dress(tile) }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scroll.bounds.width > 0, scroll.bounds.width != lattice.width else { return }
        arrange()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        for tile in spare.values.joined() { tile.removeFromSuperview() }
        spare = [:]
    }

    // MARK: - what the page says

    func update(_ new: PhotoGrid, _ context: PhotoGrid.Context) {
        let old = grid
        grid = new
        withTransaction(context.transaction) { header.rootView = framed(new.header, context.environment) }
        guard lattice.width > 0 else { return }
        let changed = !new.photos.isSame(as: old.photos)
        let leveled = new.level != old.level && new.level != level
        if leveled { level = new.level }
        let change = { [self] in
            if changed || leveled || abs(headerHeight - lattice.top) > 0.5 { arrange(from: changed ? old.photos : nil) }
            if scroll.contentInset.bottom != new.foot { scroll.contentInset.bottom = new.foot; settle() }
        }
        // Photos that come or go side by side make the others move up. In another order or under another filter each would fly its
        // own way, and with none left the page would run past rows that are not laid out: there one wall fades into the other.
        let place = changed ? new.photos.places(from: old.photos) : { $0 }
        let shifts = changed ? tiles.keys.filter { $0.columns == lattice.columns }.compactMap { key in place(key.photo).map { $0 - key.photo } } : []
        let fades = changed && (shifts.isEmpty || Set(shifts).count > 3)
        animated = !fades && (context.transaction.animation != nil || changed)
        if fades {
            // Only the photos: the header moves by itself.
            var wall = view.bounds
            wall.origin.y = min(max(header.view.frame.maxY - scroll.contentOffset.y, 0), wall.height)
            wall.size.height -= wall.minY
            fade(wall, change)
        } else if changed, context.transaction.animation == nil {
            UIView.animate(springDuration: 0.28, bounce: 0.15, animations: change)       // `.snappy`
        } else {
            if #available(iOS 18.0, *), !Older.forced { context.animate(changes: change) }
            else if context.transaction.animation == nil { change() } else { UIView.animate(springDuration: 0.35, bounce: 0, animations: change) }
        }
        animated = false
        slide.isEnabled = new.slide != nil
        titles = [:]
        for tile in tiles.values { dress(tile) }
        nameSections()
        load()
        if let to = new.going, to.turn != old.going?.turn {
            stop()
            fade(view.bounds) { reveal(to.photo, whole: true) }
        }
        if let closed = new.closed, closed !== old.closed { closed.land(on: tile(of: closed.id, whole: true)) }
    }

    /// `change`, done at once: what was in this part of the page fades out over it.
    private func fade(_ part: CGRect, _ change: () -> Void) {
        let before = view.resizableSnapshotView(from: part, afterScreenUpdates: false, withCapInsets: .zero)
        UIView.performWithoutAnimation(change)
        guard let before else { return }
        before.frame = part
        view.addSubview(before)
        UIView.animate(withDuration: 0.25) { before.alpha = 0 } completion: { _ in before.removeFromSuperview() }
    }

    func framed(_ content: AnyView, _ environment: EnvironmentValues) -> AnyView {
        AnyView(content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] height in
                // It grew by itself: larger type, an album's name.
                guard let self, lattice.width > 0, abs(height - lattice.top) > 0.5, link == nil else { return }
                arrange()
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .environment(\.self, environment))
    }

    var headerHeight: CGFloat {
        header.sizeThatFits(in: CGSize(width: scroll.bounds.width, height: .greatestFiniteMagnitude)).height.rounded(.up)
    }

    // MARK: - at rest

    var window: CGFloat { scroll.bounds.height }

    /// Where the page may stand.
    func within(_ y: CGFloat) -> CGFloat {
        let inset = scroll.adjustedContentInset
        return max(min(y, lattice.top + lattice.height + inset.bottom - window), -inset.top)
    }

    /// Back into the page, which has become shorter; not under a finger.
    func settle() {
        guard !scroll.isTracking, !scroll.isDecelerating else { return }
        let y = within(scroll.contentOffset.y)
        if y != scroll.contentOffset.y { scroll.contentOffset.y = y }
    }

    /// Lays the wall out anew: other photos (`old`: those before), another width, a taller header. The photos at the top of the
    /// window stay where they are, or in its middle when the width changes, unless the page itself stands at its top.
    func arrange(from old: WallPhotos? = nil) {
        stop()
        changing = true
        let width = scroll.bounds.width, first = lattice.width == 0, wider = !first && width != lattice.width
        let place = old.map { grid.photos.places(from: $0) } ?? { $0 }
        let y = scroll.contentOffset.y, line = y + scroll.adjustedContentInset.top
        var held: (photo: Int, at: CGFloat)?
        if !first, line > lattice.top + 1 {
            let from = wider ? max(y + height / 2, lattice.top) : line + 1
            for i in lattice.photos(lattice.sheet, from: from, to: max(y + height, from + 1)) {
                guard let now = place(i) else { continue }
                held = (now, wider ? window / 2 : lattice.frame(i, lattice.sheet).midY - y)
                break
            }
        }
        height = window
        if old != nil {
            run = nil
            slide.isEnabled = false         // a slide under way counts the photos that were
            albumShapes = nil
            var kept: [PhotoTile.Key: PhotoTile] = [:]
            for (key, tile) in tiles {
                if key.turn == 0, let now = place(key.photo) {
                    tile.key = PhotoTile.Key(columns: key.columns, photo: now)
                    kept[tile.key] = tile
                } else {
                    UIView.animate(withDuration: 0.2) { tile.strength = 0 } completion: { [self] _ in put(away: tile) }
                }
            }
            tiles = kept
            for plate in plates.values { put(away: plate) }
            plates = [:]
        }
        if width != lattice.width {
            for tile in tiles.values { tile.clear() }
            for plane in planes.values { plane.removeFromSuperview() }
            (tiles, planes, spare) = ([:], [:], [:])
        }
        lattice.width = width
        lattice.count = grid.photos.count
        lattice.top = headerHeight
        lattice.stops = PhotoGrid.levels.map { LabLayout.tilesPerRow($0, width: width) }
        measure()
        lattice.rest(lattice.stops[PhotoGrid.levels.firstIndex(of: level) ?? 1])
        scroll.contentInset.bottom = grid.foot
        scroll.contentSize = CGSize(width: width, height: lattice.top + lattice.height)
        let next = within(held.map { lattice.frame($0.photo, lattice.sheet).midY - $0.at } ?? (first ? -scroll.adjustedContentInset.top : scroll.contentOffset.y))
        if next != scroll.contentOffset.y { scroll.contentOffset.y = next }
        changing = false
        laid = 0..<0
        layout()
        stock()
    }

    /// The page goes to a photo that is out of sight.
    func reveal(_ photo: Int, whole: Bool) {
        let f = lattice.frame(photo, lattice.sheet), inset = whole ? scroll.adjustedContentInset : .zero
        let top = scroll.contentOffset.y + inset.top, foot = scroll.contentOffset.y + window - inset.bottom
        guard whole ? f.minY < top || f.maxY > foot : f.maxY <= top || f.minY >= foot else { return }
        scroll.contentOffset.y = within(f.midY - window / 2)
    }

    /// The photos' own shapes, for one a row.
    func measure() {
        guard lattice.stops.first == 1 else { lattice.whole = nil; return }
        switch grid.photos {
        case .kept(let photos):
            lattice.whole = WallLattice.whole(photos.count) { let s = photos[$0].thumbnail.size; return s.height / max(s.width, 1) }
        case .album(let assets, _):
            lattice.whole = albumShapes
            guard albumShapes == nil else { return }
            measuring?.cancel()
            // Fifty thousand of them take a while to ask for.
            measuring = Task { [weak self] in
                let shapes = await Task.detached(priority: .userInitiated) {
                    WallLattice.whole(assets.count) { let a = assets.object(at: $0); return CGFloat(a.pixelHeight) / CGFloat(max(a.pixelWidth, 1)) }
                }.value
                guard let self, !Task.isCancelled, case .album(let now, _) = grid.photos, now === assets else { return }
                albumShapes = shapes
                if link == nil { if lattice.columns == 1 { arrange() } else { lattice.whole = shapes } }
            }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let dy = scroll.contentOffset.y - offset
        offset = scroll.contentOffset.y
        if let p = fingers, dy != 0 {           // what is between the fingers stays there
            lattice.move(by: dy)
            floor += dy
            fingers = CGPoint(x: p.x, y: p.y + dy)
        }
        if !changing, fingers == nil { layout() }       // under the fingers, every frame does
    }
}

/// The tiles lie in it as they were needed; VoiceOver reads them in the wall's order.
final class Ground: UIView {
    var inOrder: () -> [PhotoTile] = { [] }
    override var accessibilityElements: [Any]? { get { inOrder() } set {} }
}
