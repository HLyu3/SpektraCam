//  PhotoLibraryView+Wall.swift — the filter chips and sort menu, and what the wall (`PhotoGrid`) shows of the library: its
//  photos in order, their tiles, sections and menus. Split out of PhotoLibraryView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

extension PhotoLibraryView {
    var sectionHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            if selecting {
                Text(showingSystemPhotos ? String(localized: "轻点选择") : String(localized: "轻点选择 · 横向滑动连选"))   // 系统相册: taps only
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.labCream.opacity(0.76))
                Spacer()
                Text(showingSystemPhotos ? "\(selectedAssets.count)" : "\(selected.count) / \(visiblePhotos.count)")
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.labCream.opacity(0.5))
            } else {
                ScrollViewReader { row in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if source == "photos" { chip(String(localized: "系统相册"), "photos", symbol: "photo.on.rectangle") }
                        chip(String(localized: "全部 \(model.library.count)"), "all")
                        chip(String(localized: "拍摄"), "captured", symbol: "camera")
                        chip(String(localized: "导入"), "imported")
                        chip(String(localized: "收藏"), "favorite", symbol: "heart")
                        chip(String(localized: "已调色"), "edited")
                        chip("RAW", "raw")
                        if count("pair") > 0 { chip(String(localized: "双拼"), "pair") }
                        starChip.id("stars")
                        filmChip.id("film")
                        if !model.capture.recorded.isEmpty { clipsChip }
                        if !model.trash.isEmpty { trashChip }
                    }
                }
                // Off at the screen's edge on the left, and the last one clear of the soft edge on the right.
                .contentMargins(.leading, 14, for: .scrollContent)
                .contentMargins(.trailing, 32, for: .scrollContent)
                .padding(.leading, -14)
                // The chosen one into sight: at the row's soft edge it stayed half hidden.
                .onChange(of: filter, initial: true) { withAnimation(.snappy) { row.scrollTo(["film", "stars"].first { filter.hasPrefix($0 + ":") } ?? filter, anchor: .center) } }
                }
                // Clipped, with a soft edge: the chips used to run on under the sort button.
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
                if showingSystemPhotos { PhotoAlbumMenu(feed: photosFeed) } else { cullButton; sortMenu.fixedSize() }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)        // as large as fits the capsules
    }

    /// 挑片, always in reach beside the sort (it was the last chip of the row, off screen); the count of
    /// never-exported shots on it.
    var cullButton: some View {
        let unexported = model.unexportedShots().count
        return Button { culling = true } label: {
            Image(systemName: "checkmark.rectangle.stack")
                .font(.system(.caption, weight: .bold))
                .foregroundStyle(unexported > 0 ? Color.labRed : Color.labCream.opacity(0.85))
                .frame(width: 32, height: 32)
                .labGlassInteractive(in: Circle())
                .overlay(alignment: .topTrailing) {
                    if unexported > 0 {
                        Text("\(unexported)")
                            .fixedSize()
                            .font(.system(.caption2, weight: .bold).monospacedDigit())
                            .foregroundStyle(.black)
                            .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                            .background(Color.labRed, in: Capsule())
                            .offset(x: 6, y: -5)
                    }
                }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .padding(6).contentShape(Rectangle()).padding(-6)   // a 44 pt target around the 32 pt circle
        .accessibilityLabel(unexported > 0 ? String(localized: "挑片，\(unexported) 张没导出") : String(localized: "挑片"))
        .accessibilityRemoveTraits(.isSelected)      // a checkmark symbol brings it along
    }

    /// One filter, a tap away; the chosen one lit in amber.
    func chip(_ title: String, _ value: String, symbol: String? = nil) -> some View {
        let on = filter == value
        return Button {
            withAnimation(.snappy(duration: 0.2)) { filter = value }
        } label: { ChipLabel(title: title, symbol: symbol, on: on) }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .id(value)
    }

    /// 最近删除 (a sheet, not a filter), while anything is in it.
    var trashChip: some View {
        Button { showingTrash = true } label: { ChipLabel(title: String(localized: "最近删除 \(model.trash.count)"), symbol: "trash") }
        .buttonStyle(.plain)
    }

    /// 视频冲洗 (a sheet, not a filter), while there are originals.
    var clipsChip: some View {
        Button { model.capture.clipsRequested = true } label: { ChipLabel(title: String(localized: "视频 \(model.capture.recorded.count)"), symbol: "film") }
        .buttonStyle(.plain)
    }

    /// The films some photo is on, by how many.
    var filmChip: some View {
        menuChip(String(localized: "胶片"), "film", on: filter.hasPrefix("film:")) {
            let films = Dictionary(grouping: model.library, by: \.recipe.filmID).sorted { $0.value.count > $1.value.count }
            ForEach(films, id: \.key) { film, photos in
                Button("\(model.filmName(for: film)) · \(photos.count)") { filter = "film:" + film }
            }
        }
    }

    /// 星级: so many stars or more, or the photos that have none.
    var starChip: some View {
        menuChip(String(localized: "星级"), "star", on: filter.hasPrefix("stars:")) {
            ForEach([5, 4, 3, 2, 1, 0], id: \.self) { n in
                Button("\(Self.starsTitle(n)) · \(count("stars:\(n)"))") { filter = "stars:\(n)" }
            }
        }
    }

    static func starsTitle(_ n: Int) -> String {
        switch n {
        case 0: String(localized: "没评星")
        case 5: String(localized: "5 星")
        default: String(localized: "\(n) 星及以上")
        }
    }

    private func menuChip(_ title: String, _ symbol: String, on: Bool, @ViewBuilder items: () -> some View) -> some View {
        Menu(content: items) { ChipLabel(title: on ? filterTitle : title, symbol: symbol, on: on, opens: true) }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: - filters

    func matches(_ p: LibraryPhoto, _ f: String) -> Bool {
        switch f {
        case "imported": return !p.captured && p.pair == nil && p.double == nil
        case "captured": return p.captured
        case "favorite": return p.favorite
        case "raw": return p.isRAW
        case "edited": return p.isEdited
        case "pair": return p.pair != nil
        default:
            if f.hasPrefix("film:") { return p.recipe.filmID == String(f.dropFirst(5)) }
            if f.hasPrefix("stars:"), let n = Int(f.dropFirst(6)) { return n == 0 ? p.rating == 0 : p.rating >= n }
            return true
        }
    }

    var visiblePhotos: [LibraryPhoto] {
        let shown = model.library.filter { matches($0, filter) }
        func date(_ p: LibraryPhoto) -> Date { sort == "shot" ? p.takenAt : p.createdAt }
        let newest: [LibraryPhoto]
        if sort == "film" {
            // The films in order of their names, once: comparing the names of every two photos held a large wall up.
            var films: [(id: String, name: String)] = Set(shown.map(\.recipe.filmID)).map { ($0, model.filmName(for: $0)) }
            films.sort { a, b in a.name == b.name ? a.id < b.id : a.name.localizedStandardCompare(b.name) == .orderedAscending }
            var place: [String: Int] = [:]
            for (i, film) in films.enumerated() { place[film.id] = i }
            newest = shown.sorted {
                let a = place[$0.recipe.filmID] ?? 0, b = place[$1.recipe.filmID] ?? 0
                return a == b ? $0.createdAt > $1.createdAt : a < b
            }
            return oldestFirst ? Array(newest.reversed()) : newest
        }
        newest = shown.sorted { date($0) > date($1) }
        return oldestFirst ? Array(newest.reversed()) : newest
    }

    var sortMenu: some View {
        Menu {
            Picker(String(localized: "排序"), selection: $sort) {
                Label(String(localized: "拍摄时间"), systemImage: "camera").tag("shot")
                Label(String(localized: "添加时间"), systemImage: "plus.square.on.square").tag("added")
                Label(String(localized: "胶片"), systemImage: "film").tag("film")
            }
            Picker(String(localized: "顺序"), selection: $oldestFirst) {
                Text(sort == "film" ? "A → Z" : String(localized: "新的在前")).tag(false)
                Text(sort == "film" ? "Z → A" : String(localized: "旧的在前")).tag(true)
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(.caption, weight: .bold))
                .foregroundStyle(Color.labCream.opacity(0.85))
                .frame(width: 32, height: 32)
                .labGlassInteractive(in: Circle())
        }
        .padding(6).contentShape(Rectangle()).padding(-6)   // a 44 pt target around the 32 pt circle
        .accessibilityLabel(String(localized: "排序"))
    }

    func count(_ f: String) -> Int { model.library.filter { matches($0, f) }.count }

    var filterTitle: String {
        switch filter {
        case "imported": return String(localized: "导入")
        case "captured": return String(localized: "拍摄")
        case "favorite": return String(localized: "收藏")
        case "raw": return "RAW"
        case "edited": return String(localized: "已调色")
        case "pair": return String(localized: "双拼")
        case "photos": return String(localized: "系统相册")
        default:
            if filter.hasPrefix("film:") { return model.filmName(for: String(filter.dropFirst(5))) }
            if filter.hasPrefix("stars:"), let n = Int(filter.dropFirst(6)) { return Self.starsTitle(n) }
            return String(localized: "全部照片")
        }
    }

    // MARK: - the wall

    /// Tiles a row. The steps there were before 2026-12-27 (2, 4, 7, 10, 14) come to the nearest there is.
    var level: Binding<Int> {
        func away(_ n: Int) -> Double { abs(log(Double(n) / Double(max(columnCount, 1)))) }
        return Binding { PhotoGrid.levels.min { away($0) < away($1) } ?? 3 } set: { columnCount = $0 }
    }

    var foot: CGFloat { selecting ? 148 : 100 }

    /// The photo's large develop; made, if there is none, once its tile has stood there a moment.
    func large(_ id: UUID) async -> UIImage? {
        if let kept = model.keptLargeDevelop(for: id) { return kept }
        try? await Task.sleep(for: .seconds(0.5))
        return Task.isCancelled ? nil : await model.largeDevelop(for: id)
    }

    var libraryWall: PhotoGrid {
        let photos = visiblePhotos
        return PhotoGrid(
            header: AnyView(top(photos.count)), photos: .kept(photos), level: level, foot: foot,
            face: { face(photos[$0], $1) }, large: { await large(photos[$0].id) }, words: { words(photos[$0]) },
            section: { section(photos[$0], months: $1) }, heading: { heading(photos[$0], months: $1) }, named: sort == "film",
            sought: model.editor.closedPhotoID.flatMap { id in photos.firstIndex { $0.id == id } },
            going: going.flatMap { g in photos.firstIndex { $0.id == g.id }.map { ($0, g.turn) } },
            tap: { if selected.remove(photos[$0].id) == nil { selected.insert(photos[$0].id) } },
            // 查看 first, as Photos does (the owner, 2026-11-17); 编辑 is in the viewer and the long-press menu.
            viewer: selecting ? nil : { opened in
                AnyView(PhotoViewer(model: model, ids: photos.map(\.id), opened: opened, current: opened.id).environment(model))
            },
            menu: { selecting ? nil : menu(photos[$0], at: $1) },       // while selecting, a finger held and moved is a slide
            // Every photo from the first to the finger (in the wall's order) is selected, or taken out when the first one was.
            slide: !selecting ? nil : { from, to, begins in
                if begins { sliding = (selected, !selected.contains(photos[from].id)) }
                guard let sliding else { return }
                let range = photos[min(from, to)...max(from, to)].map(\.id)
                let next = sliding.adding ? sliding.base.union(range) : sliding.base.subtracting(range)
                if next != selected { selected = next }
            })
    }

    func face(_ photo: LibraryPhoto, _ level: Int) -> TileFace {
        var face = TileFace(picture: .kept(photo.thumbnail))
        face.selected = selecting ? selected.contains(photo.id) : nil
        face.developing = model.developingIDs.contains(photo.id)
        if level < 10 {             // smaller, the marks cover a third of the picture
            face.edited = photo.isEdited
            face.signs = [(photo.captured, "camera.fill"), (photo.pair != nil, "rectangle.split.2x1.fill"),
                          (photo.double != nil, "square.2.layers.3d.fill"), (photo.variantOf != nil, "square.on.square")]
                .compactMap { $0.0 ? $0.1 : nil }
            face.hdr = photo.recipe.hdr == true
            face.favorite = photo.favorite
            face.rating = photo.rating
        }
        if level < 5 {
            face.name = model.shortFilmName(for: photo.recipe.filmID)
            face.source = model.recipeSourcePhotoID == photo.id
        }
        return face
    }

    func words(_ photo: LibraryPhoto) -> (label: String, value: String) {
        (photo.name, [model.recipeSourcePhotoID == photo.id ? String(localized: "配方来源") : nil,
                      model.filmName(for: photo.recipe.filmID),
                      photo.isEdited ? String(localized: "已调色") : nil,
                      photo.rating > 0 ? String(localized: "\(photo.rating) 星") : nil,
                      photo.favorite ? String(localized: "已收藏") : nil].compactMap { $0 }.joined(separator: ", "))
    }

    /// The date the wall's order goes by.
    private func date(_ photo: LibraryPhoto) -> Date { sort == "shot" ? photo.takenAt : photo.createdAt }

    private func section(_ photo: LibraryPhoto, months: Bool) -> AnyHashable {
        sort == "film" ? photo.recipe.filmID : Self.start(date(photo), months: months)
    }

    private func heading(_ photo: LibraryPhoto, months: Bool) -> String {
        sort == "film" ? model.filmName(for: photo.recipe.filmID) : Self.title(date(photo), months: months)
    }

    /// The day a photo stands under; zoomed out, the month.
    static func start(_ date: Date, months: Bool) -> Date {
        let calendar = Calendar.current
        return months ? calendar.dateInterval(of: .month, for: date)?.start ?? date : calendar.startOfDay(for: date)
    }

    static func title(_ date: Date, months: Bool) -> String {
        let calendar = Calendar.current
        return months ? date.formatted(.dateTime.year().month(.wide))
            : calendar.isDateInToday(date) ? String(localized: "今天") : calendar.isDateInYesterday(date) ? String(localized: "昨天")
            // Date only: `.year(.omitted)` on a date style brought the time back ("0:00").
            : calendar.isDate(date, equalTo: .now, toGranularity: .year)
                ? date.formatted(.dateTime.month().day().weekday())
                : date.formatted(.dateTime.year().month().day().weekday())
    }

    /// A photo's long-press menu; `frame` is its tile's, in the window.
    func menu(_ photo: LibraryPhoto, at frame: CGRect) -> UIMenu {
        func item(_ title: String, _ symbol: String, _ attributes: UIMenuElement.Attributes = [], _ run: @escaping @MainActor () async -> Void) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol), attributes: attributes) { _ in Task { await run() } }
        }
        func group(_ items: [UIMenuElement]) -> UIMenu { UIMenu(options: .displayInline, children: items) }
        func isHere(_ id: UUID) -> Bool { model.library.contains { $0.id == id } }

        // The three used most, as a row of icons on top (as Photos does).
        let first = group([
            item(String(localized: "编辑"), "slider.horizontal.3") { await model.openLibraryPhoto(photo.id) },
            item(photo.favorite ? String(localized: "取消收藏") : String(localized: "加入收藏"), photo.favorite ? "heart.slash" : "heart") { model.toggleFavorite(photo.id) },
            item(String(localized: "信息"), "info.circle") { infoFor = photo.id }
        ])
        first.preferredElementSize = .medium
        let stars = UIMenu(title: String(localized: "星级"), image: UIImage(systemName: photo.rating > 0 ? "star.fill" : "star"), children: [5, 4, 3, 2, 1, 0].prefix(photo.rating > 0 ? 6 : 5).map { n in
            let rate = item(n == 0 ? String(localized: "去掉星级") : String(localized: "\(n) 星"), n == 0 ? "star.slash" : "star") { model.rate([photo.id], n) }
            rate.state = photo.rating == n ? .on : .off
            return rate
        })

        var recipe = [item(String(localized: "复制配方"), "doc.on.doc") { copyRecipe(from: photo.id) }]
        if let copied = model.clipboardRecipe {
            if model.recipeSourcePhotoID != photo.id {
                recipe.append(item(String(localized: "粘贴配方 · \(model.filmName(for: copied.filmID))"), "doc.on.clipboard") { await model.pasteRecipe(to: [photo.id]) })
            }
            recipe.append(item(String(localized: "清除复制的配方"), "xmark.circle") { model.clearClipboard() })
        }

        var more: [UIMenuElement] = [UIMenu(title: String(localized: "建立副本"), image: UIImage(systemName: "plus.square.on.square"), children: [
            item(String(localized: "复制当前调整"), "square.on.square") { model.makeVariant(of: photo.id, clone: true) },
            item(String(localized: "从头开始"), "square.dashed") { model.makeVariant(of: photo.id, clone: false) }
        ])]
        // Made again only while the two pictures it is of are still here.
        if let spec = photo.double, isHere(spec.bottom), isHere(spec.top) {
            more.append(item(String(localized: "编辑多重曝光"), "square.2.layers.3d") { doubling = Composing(spec: spec, replacing: photo.id) })
        }
        if let spec = photo.pair, isHere(spec.left), isHere(spec.right) {
            more.append(item(String(localized: "编辑双拼"), "rectangle.split.2x1") { pairing = Composing(spec: spec, replacing: photo.id) })
        }

        return UIMenu(children: [
            first, group([stars]), group(recipe), group(more),
            group([item(String(localized: "导出原片"), "doc.badge.arrow.up") { await model.shareOriginal(photo.id) }]),
            group([item(String(localized: "删除"), "trash", .destructive) { (deleteIDs, deleteFrom, showingDelete) = ([photo.id], frame, true) }])
        ])
    }
}

/// A chip over a wall; the chosen filter's is lit in amber. `opens`: a menu.
struct ChipLabel: View {
    let title: String
    var symbol: String?
    var on = false, opens = false

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
            Text(title)
            if opens { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
        }
        .font(.system(.caption, weight: .semibold))
        .padding(.horizontal, 11)
        .frame(height: 30)
        .foregroundStyle(on ? Color.black : Color.labCream.opacity(0.8))
        .background(on ? Color.labRed : Color.white.opacity(0.07), in: Capsule())
    }
}
