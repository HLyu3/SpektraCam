//  PhotoViewer.swift — 查看: a tap on the wall shows the developed photo, as Photos does; 编辑 opens the editor.
//  Swipe through the wall in its own order (filter and sort), pinch or double-tap to zoom, hold to see the original.
//  `PhotoCompare`: two selected photos one over the other (side by side when the phone is turned), zoomed together.
//
//  The picture is the wall's thumbnail at once, then the large develop the light table keeps too (`largeDevelop`).

import SwiftUI

/// The sharp pictures and originals of the pages at hand, in a class: SwiftUI keeps closures of earlier bodies (the
/// strip's buttons out of sight above all), each with a copy of the view's state, and a dictionary there kept the
/// pictures of pages long gone, up to 36 MB each.
@MainActor @Observable private final class PagePictures {
    var large: [UUID: UIImage] = [:]
    var originals: [UUID: UIImage] = [:]
    /// Whose sharp picture could not be developed: the original is gone or cannot be read.
    var failed: Set<UUID> = []
    var unreadable: Set<UUID> = []          // no original to hold up
}

struct PhotoViewer: View {
    var model: ViewModel
    @State var ids: [UUID]
    /// The way back into the wall: into the tile of the photo this has come to.
    let opened: OpenedPhoto
    @State var current: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var chrome = true
    @State private var exportQuestion: UUID?
    @State private var exporting = false
    /// 照片信息 open for this photo.
    @State private var infoFor: UUID?
    @State private var deleting = false
    // Paging is our own (a horizontal drag at 1×): a page TabView never swiped — the pictures' own gestures
    // (zoom, pan, hold) took every touch from its scroll view.
    @State private var dragX: CGFloat = 0
    /// What the finger on the picture does.
    private enum Drag { case turns, pulls }
    @State private var drag: Drag?
    /// Pulled down, the page goes back to the wall: how far the finger has taken the picture, and from where.
    @State private var pull: (by: CGSize, from: CGPoint)?
    @State private var height: CGFloat = 800
    /// Where a page turn still under way goes: a flick on top of it starts from there (quick flicks were lost).
    @State private var turning: Int?
    /// The current page's zoom, as its scroll view reports it (`ZoomingImage`): above 1 the page pans, not pages.
    @State private var zoom: CGFloat = 1
    /// Bumped to put the current page back to 1× (a page change).
    @State private var unzoom = 0
    @State private var holding = false
    @State private var pictures = PagePictures()
    @State private var opening = false

    private var index: Int { ids.firstIndex(of: current) ?? 0 }
    /// The page shown, then its neighbours.
    private var near: [UUID] { [index, index + 1, index - 1].filter(ids.indices.contains).map { ids[$0] } }
    private var photo: LibraryPhoto? { model.library.first { $0.id == current } }
    /// What the sharp pictures follow: the page, its photo's wall picture (new once a pasted look is developed) and whether
    /// the engine is free to make them.
    private struct Page: Equatable { let id: UUID, picture: ObjectIdentifier?, idle: Bool }

    /// How much of the wall shows behind the page, 0…1: the more the further it is pulled down, or pinched small.
    private var behind: CGFloat { opened.closing ?? min(pull.map { 2 * $0.by.height / height } ?? shown(at: zoom), 1) }
    private func shown(at zoom: CGFloat) -> CGFloat { min(max(3 * (0.99 - zoom), 0), 1) }
    private var bars: Bool { chrome && pull == nil && behind == 0 }

    /// Back into the wall, from where the picture is now.
    private func close() {
        opened.closing = opened.pinched.map { shown(at: $0.scale) } ?? behind       // `zoom` is back at 1 as the fingers leave
        dismiss()
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            // From page to page: the screen's side insets too, or the next photo shows in the folded Duo's status bar strip.
            let step = w + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing + 16
            ZStack {
                ForEach(max(index - 1, 0)...min(index + 1, ids.count - 1), id: \.self) { i in
                    page(ids[i], size: proxy.size, isCurrent: i == index)
                        // As in Photos: with the finger, and smaller the further down.
                        .scaleEffect(1 - 0.66 * (pull?.by.height ?? 0) / h, anchor: UnitPoint(x: (pull?.from.x ?? 0) / w, y: (pull?.from.y ?? 0) / h))
                        .offset(x: CGFloat(i - index) * step + dragX + (pull?.by.width ?? 0), y: pull?.by.height ?? 0)
                        .opacity(i == index || pull == nil ? 1 : 0)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            // SwiftUI's own drag tells nothing until the finger is up: it waits for the picture's recognizers.
            .touch(PictureTouch(on: zoom <= 1.01, UIPanGestureRecognizer()) { dragged($0, from: $1, page: w, step: step) })
            // UIKit's too: as SwiftUI's, the drag took the finger over once it had wandered 10 pt, and the original went while it was held.
            .touch(PictureTouch({ let hold = UILongPressGestureRecognizer(); hold.minimumPressDuration = 0.3; return hold }()) { press, _ in
                if press.state != .changed { holding = press.state == .began }
            })
        }
        .ignoresSafeArea(edges: .vertical)      // zoomed, the picture runs under the bars, not to a line below the clock
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .background(Color.black.opacity(opened.flying ? 0 : 1 - behind).ignoresSafeArea())
        .overlay(alignment: .top) { if bars { topBar.floatsOverPicture().transition(.opacity) } }
        .overlay(alignment: .bottom) { if bars { bottomBar.floatsOverPicture().transition(.opacity) } }
        .animation(.labChoice, value: bars)
        .onChange(of: zoom < 0.99) { _, small in if small { opened.lift() } else { opened.settle() } }
        // What the picture is: the wall's small one until the sharp develop lands, and a screen-sized develop when zoomed
        // (the export is full size).
        // Under the top bar: at the bottom the bar and the home indicator covered it.
        .overlay(alignment: .top) {
            let note = pictures.large[current] == nil
                ? pictures.failed.contains(current) ? String(localized: "没能冲洗出清晰版，看到的是小图") : String(localized: "清晰版冲洗中…") : zoom > 1.5 ? String(localized: "预览图放大会略模糊，导出是原图全尺寸") : nil
            if let note, !holding, pull == nil, behind == 0 {
                Text(note).font(.caption2.weight(.medium)).foregroundStyle(Color.labCream.opacity(0.85))
                    .padding(.horizontal, 10).frame(height: 24)
                    .labGlassNote(in: Capsule())
                    .padding(.top, chrome ? 56 : 12)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            if holding {
                Text(pictures.originals[current] != nil ? String(localized: "原图")
                     : pictures.unreadable.contains(current) ? String(localized: "无法读取原图") : String(localized: "原图载入中…"))
                    .font(.caption.weight(.semibold)).padding(.horizontal, 10).frame(height: 24)
                    .labGlassNote(in: Capsule()).padding(.top, 70)
            }
        }
        // The export under way (the wall's own note is under this page).
        .overlay {
            if exporting {
                HStack(spacing: 8) {
                    ProgressView().tint(Color.labCream)
                    Text(String(localized: "正在导出…"))
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.labCream)
                .padding(.horizontal, 16).frame(height: 40)
                .labGlassNote(in: Capsule())
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(.labChoice, value: exporting)
        .libraryNote(model)
        .statusBarHidden(!chrome)
        .preferredColorScheme(.dark)
        .onChange(of: current) { _, id in opened.id = id; resetZoom() }
        .onChange(of: holding) { _, on in
            let id = current
            guard on, pictures.originals[id] == nil else { return }
            pictures.unreadable.remove(id)
            Task {
                let original = await model.originalPreview(for: id)
                pictures.originals[id] = original
                if original == nil { pictures.unreadable.insert(id) }
            }
        }
        // The page shown first, then its neighbours, so a swipe lands on a sharp picture.
        .task(id: Page(id: current, picture: (photo?.thumbnail).map(ObjectIdentifier.init), idle: model.engineIdle)) {
            let warm = current
            // Only those kept: a develop is 25 MB once drawn, and every page seen held on to its own. One older than its
            // wall picture is of the look before a paste.
            pictures.large = pictures.large.filter { near.contains($0.key) && model.keptLargeDevelopURL(for: $0.key) != nil }
            pictures.originals = pictures.originals.filter { $0.key == warm }
            try? await Task.sleep(for: .milliseconds(150))
            while opened.flying, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(16)) }     // it would take the frames of its way in
            if Task.isCancelled { return }                 // flicked past: nothing is decoded or developed for it
            Task { await model.warmPreviewFrame(warm) }    // so 编辑 finds the decode ready
            for id in near where pictures.large[id] == nil {
                pictures.failed.remove(id)
                guard let image = await model.largeDevelop(for: id) else {
                    if !Task.isCancelled, model.engineIdle { pictures.failed.insert(id) }        // busy: this runs again once it is not
                    continue
                }
                let ready = await image.byPreparingForDisplay() ?? image       // decoded here, not in its first frame
                if near.contains(id) { pictures.large[id] = ready }
                if Task.isCancelled { return }
            }
            // A RAW's original takes a second to develop: ready before it is held up, but never fetched from iCloud for this.
            guard let photo, photo.isRAW, pictures.originals[warm] == nil, await model.originalIsHere(photo), !Task.isCancelled else { return }
            let original = await model.originalPreview(for: warm)
            if !Task.isCancelled, let original { pictures.originals[warm] = original }
        }
#if DEBUG
        .onTour { what in
            switch what {
            case "viewer:close": close()
            case "viewer:edit": openEditor()
            case "viewer:chrome": withAnimation(.labChoice) { chrome.toggle() }
            case "viewer:next":
                turning = index + 1
                withAnimation(.easeOut(duration: 0.22)) { dragX = -408 } completion: { arrive() }
            case "viewer:drag": Task { for i in 0..<60 { dragX = -CGFloat(i < 30 ? i : 60 - i) * 5; try? await Task.sleep(for: .milliseconds(8)) }; dragX = 0 }
            default: break
            }
        }
#endif
        .sheet(isPresented: Binding(get: { infoFor != nil }, set: { if !$0 { infoFor = nil } })) {
            if let infoFor { InfoSheet(model: model, id: infoFor) }
        }
    }

    /// One finger at 1×: across, it turns the page; down, it takes the picture back to the wall, as in Photos.
    private func dragged(_ pan: UIPanGestureRecognizer, from: CGPoint, page: CGFloat, step: CGFloat) {
        let way = pan.translation(in: nil), speed = pan.velocity(in: nil)
        switch pan.state {
        case .began:
            guard !holding, opened.closing == nil, abs(speed.x) > abs(speed.y) || speed.y > 0 else { return }
            arrive()
            drag = abs(speed.x) > abs(speed.y) ? .turns : .pulls
            if drag == .pulls { opened.lift(); pull = (.zero, from) }
        case .changed:
            guard let drag else { return }
            guard pan.numberOfTouches == 1 else { return letGo() }
            if drag == .pulls { pull?.by = CGSize(width: way.x, height: max(way.y, 0)); return }
            // Resist past the first and the last.
            let edge = (index == 0 && way.x > 0) || (index == ids.count - 1 && way.x < 0)
            dragX = edge ? way.x / 3 : way.x
        case .ended where drag == .turns:
            drag = nil
            let swipe = way.x + speed.x / 4
            var next = index
            if swipe < -page / 3, index < ids.count - 1 { next += 1 }
            if swipe > page / 3, index > 0 { next -= 1 }
            if next != index { turning = next }
            // On from the finger, as fast as it went.
            let to = CGFloat(index - next) * step, left = to - dragX
            let push = abs(left) > 1 ? min(max(speed.x / left, 0), 20) : 0
            withAnimation(.interpolatingSpring(duration: 0.32, bounce: 0, initialVelocity: push)) { dragX = to } completion: { if turning == next { arrive() } }
        case .ended where drag == .pulls && way.y > 24 && speed.y > -100:       // else it was pushed back up
            close()
        default:
            letGo()
        }
    }

    /// The picture goes back to where it was.
    private func letGo() {
        guard drag != nil else { return }
        drag = nil
        withAnimation(.labChoice) { dragX = 0; pull?.by = .zero } completion: {
            guard drag != .pulls else { return }
            pull = nil
            opened.settle()
        }
    }

    private func openEditor() {
        let id = current
        opening = true
        Task { @MainActor in
            await Task.yield()                     // the spinner shows before the photo starts to load
            await model.openLibraryPhoto(id, fades: false)
            opening = false
            guard model.editingPhotoID == id else { return NSLog("SpektraLab viewer: the editor did not open %@", id.uuidString) }
            for _ in 0..<20 where model.editor.room == nil { try? await Task.sleep(for: .milliseconds(10)) }    // laid out under this page
            opened.wallIsGone(for: model.editor.room.flatMap { room in
                model.editor.pictureSize.map { PictureFit(picture: $0, view: room.size).rect.offsetBy(dx: room.minX, dy: room.minY) }
            })
            close()
        }
    }

    /// The turn under way is done: its page is the current one.
    private func arrive() {
        guard let page = turning else { return }
        turning = nil
        current = ids[page]
        dragX = 0
    }

    private func resetZoom() { zoom = 1; unzoom += 1 }

    /// The photo is deleted: on to the next, or the one before the last; back to the wall with none left.
    private func gone(_ id: UUID) {
        guard let i = ids.firstIndex(of: id) else { return }
        guard ids.count > 1 else { return close() }
        if current == id {
            turning = nil; dragX = 0
            current = ids[i + 1 < ids.count ? i + 1 : i - 1]
        }
        ids.remove(at: i)
    }

    /// One photo: its develop (the thumbnail until the large one lands); the current one zoomed, or held for its original.
    @ViewBuilder private func page(_ id: UUID, size: CGSize, isCurrent: Bool) -> some View {
        let image = (isCurrent && holding ? pictures.originals[id] : nil) ?? pictures.large[id] ?? model.library.first { $0.id == id }?.picture
        if let image {
            if isCurrent {
                ZoomingImage(image: image, zoom: $zoom, reset: unzoom, opened: opened,
                             tap: { withAnimation(.labChoice) { chrome.toggle() } }, close: close)
                    .frame(width: size.width, height: size.height)
            } else {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(width: size.width, height: size.height)
            }
        }
    }

    private func run(_ ids: [UUID], replacing: Bool) {
        exportQuestion = nil
        exporting = true
        Task { @MainActor in
            _ = await model.exportPhotos(ids, replacingOld: replacing)
            exporting = false
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { close() } label: {
                Image(systemName: "chevron.left").font(.system(.callout, weight: .semibold)).frame(width: 44, height: 44)
                    .labGlassInteractive(in: Circle())
            }
            .accessibilityLabel(String(localized: "返回"))
            VStack(alignment: .leading, spacing: 1) {
                if let p = photo {
                    Text(model.filmName(for: p.recipe.filmID)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(p.recipe.noFilm == true ? String(localized: "原图") : model.paperName(of: p.recipe))
                        .font(.caption2).foregroundStyle(Color.labCream.opacity(0.75)).lineLimit(1)
                }
            }
            Spacer()
            // The editor opens first, under this cover, and the cover goes once it is there: dismissing first and
            // opening after a delay left the wall showing with no editor.
            Button { openEditor() } label: { if opening { ProgressView() } else { Text(String(localized: "编辑")) } }
                .disabled(opening)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.black).tint(.black)
                .padding(.horizontal, 14).frame(height: 34)
                .labGlassTint(Color.labRed, in: Capsule())
        }
        .foregroundStyle(Color.labCream)
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .background { shade(from: .top) }
    }

    /// Behind a bar: dark as far as its words, over a zoomed picture's white sky too, gone a little way past them.
    private func shade(from edge: VerticalEdge) -> some View {
        LinearGradient(stops: [.init(color: .black.opacity(0.72), location: 0), .init(color: .black.opacity(0.66), location: 0.78),
                               .init(color: .clear, location: 1)],
                       startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .padding(edge == .top ? .bottom : .top, -28)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }

    @Environment(\.labWindowWidth) private var windowWidth
    /// A small phone: five buttons beside the stars left these too narrow for a finger.
    private var tight: Bool { windowWidth < 390 }

    /// Every photo of the run as a strip of thumbnails, as Photos has: a tap goes straight to one.
    private var filmstrip: some View {
        let edge: CGFloat = LabLayout.isWide(windowWidth) ? 46 : 34
        let byID = Dictionary(model.library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 2) {
                    ForEach(ids, id: \.self) { id in
                        let on = id == current
                        Button {
                            guard !on else { return }
                            resetZoom()
                            turning = nil               // a page turn still under way does not take it back
                            current = id
                        } label: {
                            Group {
                                if let thumb = byID[id]?.thumbnail { WallPicture(picture: thumb, side: edge * 1.4) }
                                else { Color.labPanel }
                            }
                            .frame(width: on ? edge * 1.4 : edge * 0.75, height: edge)
                            .clipped()
                            .contentShape(Rectangle())      // or the cut-off sides take the taps of the pictures beside it
                            .overlay(Rectangle().strokeBorder(on ? Color.labCream : .clear, lineWidth: 1.5))
                            .padding(.horizontal, on ? 4 : 0)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(byID[id]?.name ?? "")
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .id(id)
                    }
                }
                .padding(.horizontal, 12)
                .animation(.labChoice, value: current)
            }
            .frame(height: edge)
            .onAppear { proxy.scrollTo(current, anchor: .center) }
            .onChange(of: current) { _, id in withAnimation(.labChoice) { proxy.scrollTo(id, anchor: .center) } }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
        if ids.count > 1 { filmstrip }
        HStack {
            if let p = photo {
                LabGlassGroup(spacing: 0) { HStack(spacing: 0) {
                Button { model.toggleFavorite(p.id) } label: {
                    Image(systemName: p.favorite ? "heart.fill" : "heart").frame(width: 44, height: 44)
                }
                .accessibilityLabel(p.favorite ? String(localized: "取消收藏") : String(localized: "加入收藏"))
                if !tight {
                    Button { infoFor = p.id } label: { Image(systemName: "info.circle").frame(width: 44, height: 44) }
                        .accessibilityLabel(String(localized: "照片信息"))
                }
                }.labGlass(in: Capsule()) }
                Spacer(minLength: 4)
                VStack(spacing: 0) {
                    StarRow(stars: p.rating) { model.rate([p.id], $0) }
                    Text(p.takenAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(Color.labCream.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                LabGlassGroup(spacing: 0) { HStack(spacing: 0) {
                Menu {
                    if tight { Button { infoFor = p.id } label: { Label(String(localized: "照片信息"), systemImage: "info.circle") } }
                    Button { model.copyRecipe(from: p.id) } label: { Label(String(localized: "复制配方"), systemImage: "doc.on.doc") }
                    if let r = model.clipboardRecipe, model.recipeSourcePhotoID != p.id {
                        Button { Task { @MainActor in await model.pasteRecipe(to: [p.id]) } } label: {
                            Label(String(localized: "粘贴配方 · \(model.filmName(for: r.filmID))"), systemImage: "doc.on.clipboard")
                        }
                    }
                    Button { Task { await model.shareOriginal(p.id) } } label: {
                        Label(String(localized: "导出原片"), systemImage: "doc.badge.arrow.up")
                    }
                    Button { model.makeVariant(of: p.id, clone: true) } label: {
                        Label(String(localized: "建立副本"), systemImage: "plus.square.on.square")
                    }
                } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
                .accessibilityLabel(String(localized: "更多"))
                Button { exportQuestion = p.id } label: {
                    Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                }
                .accessibilityLabel(String(localized: "导出"))
                .disabled(exporting)
                .confirmationDialog(String(localized: "导出这张？"), isPresented: Binding(get: { exportQuestion != nil }, set: { if !$0 { exportQuestion = nil } }),
                                    titleVisibility: .visible) {
                    let id = exportQuestion.map { [$0] } ?? []
                    if model.previousPrints(of: id).count > 0 {
                        Button(String(localized: "导出，替换旧的成片")) { run(id, replacing: true) }
                        Button(String(localized: "导出，旧成片也保留")) { run(id, replacing: false) }
                    } else {
                        Button(String(localized: "导出")) { run(id, replacing: false) }
                    }
                    Button(String(localized: "取消"), role: .cancel) { exportQuestion = nil }
                } message: {
                    let before = model.previousPrints(of: exportQuestion.map { [$0] } ?? [])
                    let size = model.exportOptions.size.map { " · " + $0.title } ?? ""
                    Text((before.count == 0 ? String(localized: "还没导出过。") : before.changed > 0 ? String(localized: "已经导出过，之后又改过，新成片会和旧的不一样。") : String(localized: "已经导出过，之后没改过。"))
                         + String(localized: "存到“照片”，格式：\(model.exportOptions.format.title) · \(model.exportOptions.colorSpace.title + size)。"))
                }
                Button { deleting = true } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                    .accessibilityLabel(String(localized: "删除"))
                    .disabled(exporting || opening)
                    .askingDelete([p.id], model, isPresented: $deleting) { gone(p.id) }
                }.labGlass(in: Capsule()) }
            }
        }
        }
        .font(.system(.body))
        .foregroundStyle(Color.labCream)
        .padding(.horizontal, 16)
        .background { shade(from: .bottom) }
    }
}

/// 星级: a tap on a star gives so many, on the last one given takes them off.
struct StarRow: View {
    let stars: Int
    let rate: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { n in
                Button { rate(n == stars ? 0 : n) } label: {
                    Image(systemName: n <= stars ? "star.fill" : "star")
                        .font(.footnote)
                        .foregroundStyle(n <= stars ? Color.labRed : Color.labCream.opacity(0.6))
                        .frame(maxWidth: 38).frame(height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .sensoryFeedback(.selection, trigger: stars)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "星级"))
        .accessibilityValue(stars == 0 ? String(localized: "没评星") : String(localized: "\(stars) 星"))
        .accessibilityAdjustableAction { rate(min(max(stars + ($0 == .increment ? 1 : -1), 0), 5)) }
    }
}

/// A menu's rows for a rating: 5 stars down to none.
struct StarChoices: View {
    let rate: (Int) -> Void

    var body: some View {
        ForEach([5, 4, 3, 2, 1, 0], id: \.self) { n in
            Button { rate(n) } label: { Label(n == 0 ? String(localized: "去掉星级") : String(localized: "\(n) 星"), systemImage: n == 0 ? "star.slash" : "star") }
        }
    }
}

/// Two photos, zoomed and panned together: one over the other, side by side when the screen is wider than tall.
struct PhotoCompare: View {
    var model: ViewModel
    let ids: [UUID]
    @Environment(\.dismiss) private var dismiss
    @State private var images: [UUID: UIImage] = [:]
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var area: CGSize = .zero

    /// The pan held so a pane's picture (about the pane's size) never leaves its edge for black.
    private func held(_ o: CGSize) -> CGSize {
        let wide = area.width > area.height
        let pane = wide ? CGSize(width: area.width / 2, height: area.height) : CGSize(width: area.width, height: area.height / 2)
        let mx = pane.width * (zoom - 1) / 2, my = pane.height * (zoom - 1) / 2
        return CGSize(width: min(max(o.width, -mx), mx), height: min(max(o.height, -my), my))
    }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width > proxy.size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                ForEach(ids, id: \.self) { id in pane(id) }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
        .background(Color.black.ignoresSafeArea())
        .gesture(MagnifyGesture()
            .onChanged { zoom = min(max(baseZoom * $0.magnification, 1), 8); offset = held(offset) }
            .onEnded { _ in baseZoom = zoom; baseOffset = offset })
        .simultaneousGesture(DragGesture()
            .onChanged { offset = held(CGSize(width: baseOffset.width + $0.translation.width, height: baseOffset.height + $0.translation.height)) }
            .onEnded { _ in baseOffset = offset })
        .onTapGesture(count: 2) { withAnimation(.labRoom) { zoom = zoom > 1 ? 1 : 2.5; baseZoom = zoom; offset = .zero; baseOffset = .zero } }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(.subheadline, weight: .semibold)).frame(width: 38, height: 38)
                    .labGlassInteractive(in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(String(localized: "关闭"))
            .foregroundStyle(Color.labCream).padding(12)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .task(id: model.engineIdle) {
            for id in ids where images[id] == nil {
                if let image = await model.largeDevelop(for: id) { images[id] = image }
            }
        }
    }

    private func pane(_ id: UUID) -> some View {
        let p = model.library.first { $0.id == id }
        return ZStack(alignment: .bottomLeading) {
            Color.black
            if let image = images[id] ?? p?.picture {
                Image(uiImage: image).resizable().scaledToFit().scaleEffect(zoom).offset(offset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)       // in the middle: the stack's corner is the name's
            }
            if let p {
                Text(model.filmName(for: p.recipe.filmID) + (p.recipe.noFilm == true ? "" : " · " + model.paperName(of: p.recipe)))
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.labCream)
                    .padding(.horizontal, 10).frame(height: 24)
                    .labGlassNote(in: Capsule()).padding(10)
            }
        }
        .clipped()
    }
}


/// A picture in a UIScrollView, as Photos zooms: pinch about the fingers, two fingers pan while pinching, the edges
/// bounce instead of showing black, double-tap zooms in about the tap. At 1× it takes no one-finger drag, so the
/// viewer's own swipe pages.
struct ZoomingImage: UIViewRepresentable {
    let image: UIImage
    @Binding var zoom: CGFloat
    /// A new value puts it back to 1×.
    let reset: Int
    /// The way back into the wall, where there is one: pinched small and let go, it closes.
    var opened: OpenedPhoto?
    let tap: () -> Void
    var close: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Lays the picture out whenever its size is known or changes. Laid out only from SwiftUI's update, a new page
    /// came up before it had a size: the image view stood at the picture's pixel size and the page showed a corner
    /// of it, "suddenly zoomed".
    final class Scroller: UIScrollView {
        var onLayout: ((UIScrollView) -> Void)?
        private var laidFor: CGSize = .zero
        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != laidFor { laidFor = bounds.size; onLayout?(self) }
        }
    }

    func makeUIView(context: Context) -> UIScrollView {
        let v = Scroller()
        v.onLayout = { [weak coordinator = context.coordinator] in coordinator?.layout($0) }
        v.delegate = context.coordinator
        v.minimumZoomScale = 1
        v.maximumZoomScale = 8
        v.bouncesZoom = true
        v.showsHorizontalScrollIndicator = false
        v.showsVerticalScrollIndicator = false
        v.contentInsetAdjustmentBehavior = .never
        v.backgroundColor = .clear
        v.isScrollEnabled = false
        let iv = UIImageView(image: image)
        iv.frame = .zero                      // sized by `layout` once the view has its bounds
        iv.contentMode = .scaleAspectFit
        v.addSubview(iv)
        context.coordinator.imageView = iv
        opened?.picture = iv
        v.pinchGestureRecognizer?.addTarget(context.coordinator, action: #selector(Coordinator.pinched(_:)))
        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        v.addGestureRecognizer(double)
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        single.require(toFail: double)
        v.addGestureRecognizer(single)
        // A finger held for the original is no tap: letting go must not put the bars away.
        let held = UILongPressGestureRecognizer()
        held.minimumPressDuration = 0.3
        held.cancelsTouchesInView = false
        held.delegate = context.coordinator
        single.require(toFail: held)
        v.addGestureRecognizer(held)
        return v
    }

    func updateUIView(_ v: UIScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if let was = c.imageView?.image, was !== image {
            // Its sharp develop, or its original under a held finger: where it is zoomed to stays. Another shape starts whole.
            let a = was.size.width * image.size.height, b = image.size.width * was.size.height, same = abs(a - b) <= 0.01 * a
            if same, image.size.width > was.size.width { c.imageView?.sharpen(image, wait: 0.15) } else { c.imageView?.image = image }
            if !same, v.zoomScale != 1 { v.setZoomScale(1, animated: false) }
        }
        if c.lastReset != reset { c.lastReset = reset; v.setZoomScale(1, animated: false) }
        c.layout(v)
    }

    @MainActor final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: ZoomingImage
        weak var imageView: UIImageView?
        var lastReset: Int
        init(_ p: ZoomingImage) { parent = p; lastReset = p.reset }

        /// The image's aspect-fit frame at 1×, and centred while it is smaller than the view.
        func layout(_ v: UIScrollView) {
            guard let iv = imageView, let img = iv.image, v.bounds.width > 0 else { return }
            if v.zoomScale == 1 {
                let k = min(v.bounds.width / img.size.width, v.bounds.height / img.size.height)
                let size = CGSize(width: img.size.width * k, height: img.size.height * k)
                iv.frame = CGRect(origin: .zero, size: size)
                v.contentSize = size
            }
            let w = iv.frame.width, h = iv.frame.height
            v.contentInset = UIEdgeInsets(top: max(0, (v.bounds.height - h) / 2), left: max(0, (v.bounds.width - w) / 2),
                                          bottom: 0, right: 0)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ v: UIScrollView) {
            layout(v)
            v.isScrollEnabled = v.zoomScale > 1.01
            if abs(parent.zoom - v.zoomScale) > 0.01 { parent.zoom = v.zoomScale }
        }

        func scrollViewDidEndZooming(_ v: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            v.isScrollEnabled = scale > 1.01
            parent.zoom = scale
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func tapped() { parent.tap() }

        /// Two fingers make it small, and it goes back into the wall.
        @objc func pinched(_ g: UIPinchGestureRecognizer) {
            guard let opened = parent.opened, let v = g.view as? UIScrollView, let iv = imageView else { return }
            if g.state == .changed {
                opened.pinched = v.zoomScale < 0.95 ? (v.zoomScale, iv.convert(iv.bounds, to: nil)) : nil
            } else if g.state == .ended, opened.pinched != nil, g.velocity < 1 {
                parent.close()
            } else if g.state != .began {
                opened.pinched = nil
            }
        }

        @objc func doubleTapped(_ g: UITapGestureRecognizer) {
            guard let v = g.view as? UIScrollView, let iv = imageView else { return }
            if v.zoomScale > 1.01 {
                v.setZoomScale(1, animated: true)
            } else {
                let p = g.location(in: iv), s: CGFloat = 2.5
                let size = CGSize(width: v.bounds.width / s, height: v.bounds.height / s)
                v.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}
