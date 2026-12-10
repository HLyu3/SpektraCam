//  PhotoLibraryView+Wall.swift — the filter chips, sort menu and the wall itself (sections, tiles, context menus).
//  Split out of PhotoLibraryView.swift (2026-12-03).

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
                        filmChip
                        if !model.trash.isEmpty { trashChip }
                    }
                    .padding(.horizontal, 1)
                }
                // Clipped, with a soft edge: the chips used to run on under the sort button.
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
                if showingSystemPhotos { PhotoAlbumMenu(feed: photosFeed) } else { cullButton; sortMenu.fixedSize() }
            }
        }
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
    }

    /// One filter, a tap away; the chosen one lit in amber.
    func chip(_ title: String, _ value: String, symbol: String? = nil) -> some View {
        let on = filter == value
        return Button {
            withAnimation(.snappy(duration: 0.2)) { filter = value }
        } label: {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
                Text(title)
            }
            .font(.system(.caption, weight: .semibold))
            .padding(.horizontal, 11)
            .frame(height: 30)
            .foregroundStyle(on ? Color.black : Color.labCream.opacity(0.8))
            .background(on ? AnyShapeStyle(Color.labRed) : AnyShapeStyle(Color.white.opacity(0.07)), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 最近删除 (a sheet, not a filter), while anything is in it.
    var trashChip: some View {
        Button { showingTrash = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "trash").font(.system(size: 10, weight: .semibold))
                Text(String(localized: "最近删除 \(model.trash.count)"))
            }
            .font(.system(.caption, weight: .semibold))
            .padding(.horizontal, 11)
            .frame(height: 30)
            .foregroundStyle(Color.labCream.opacity(0.8))
            .background(Color.white.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// The films some photo is on, by how many.
    var filmChip: some View {
        let on = filter.hasPrefix("film:")
        return Menu {
            let films = Dictionary(grouping: model.library, by: \.recipe.filmID).sorted { $0.value.count > $1.value.count }
            ForEach(films, id: \.key) { film, photos in
                Button("\(model.filmName(for: film)) · \(photos.count)") { filter = "film:" + film }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "film").font(.system(size: 10, weight: .semibold))
                Text(on ? filterTitle : String(localized: "胶片"))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.system(.caption, weight: .semibold))
            .padding(.horizontal, 11)
            .frame(height: 30)
            .foregroundStyle(on ? Color.black : Color.labCream.opacity(0.8))
            .background(on ? AnyShapeStyle(Color.labRed) : AnyShapeStyle(Color.white.opacity(0.07)), in: Capsule())
        }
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
            return true
        }
    }

    var visiblePhotos: [LibraryPhoto] {
        let shown = model.library.filter { matches($0, filter) }
        func date(_ p: LibraryPhoto) -> Date { sort == "shot" ? (p.capturedAt ?? p.createdAt) : p.createdAt }
        let newest: [LibraryPhoto]
        if sort == "film" {
            newest = shown.sorted {
                let a = model.filmName(for: $0.recipe.filmID), b = model.filmName(for: $1.recipe.filmID)
                return a == b ? $0.createdAt > $1.createdAt : a.localizedStandardCompare(b) == .orderedAscending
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
            return String(localized: "全部照片")
        }
    }

    /// The wall in sections: a day each (by the date the sort uses), or a film each when sorted by film.
    var sections: [(key: String, title: String, photos: [LibraryPhoto])] {
        var out: [(key: String, title: String, photos: [LibraryPhoto])] = []
        let calendar = Calendar.current
        for p in visiblePhotos {
            let key: String, title: String
            if sort == "film" {
                key = p.recipe.filmID
                title = model.filmName(for: key)
            } else {
                let date = sort == "shot" ? (p.capturedAt ?? p.createdAt) : p.createdAt
                if dense {
                    // Zoomed out: a section a month.
                    let month = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
                    key = "m" + String(month.timeIntervalSince1970)
                    title = month.formatted(.dateTime.year().month(.wide))
                    if out.last?.key == key { out[out.count - 1].photos.append(p) } else { out.append((key, title, [p])) }
                    continue
                }
                let day = calendar.startOfDay(for: date)
                key = String(day.timeIntervalSince1970)
                title = calendar.isDateInToday(day) ? String(localized: "今天") : calendar.isDateInYesterday(day) ? String(localized: "昨天")
                    // Date only: `.year(.omitted)` on a date style brought the time back ("0:00").
                    : calendar.isDate(day, equalTo: .now, toGranularity: .year)
                        ? day.formatted(.dateTime.month().day().weekday())
                        : day.formatted(.dateTime.year().month().day().weekday())
            }
            if out.last?.key == key { out[out.count - 1].photos.append(p) } else { out.append((key, title, [p])) }
        }
        return out
    }

    /// Hold a tile, then slide: every tile from it to the finger (in the wall's order) is selected, or
    /// deselected when the first one already was — as in Photos.
    /// shortcut: no auto-scroll at the screen's edge; lift, scroll and slide again.
    func slideSelect(at point: CGPoint) {
        guard let hit = tileFrames.first(where: { $0.value.contains(point) })?.key else { return }
        if slide == nil {
            let order = sections.flatMap { $0.photos.map(\.id) }
            guard let i = order.firstIndex(of: hit) else { return }
            slide = SlideRun(order: order, anchor: i, adding: !selected.contains(hit), base: selected)
        }
        guard let run = slide, let i = run.order.firstIndex(of: hit) else { return }
        var range = Set(run.order[min(run.anchor, i)...max(run.anchor, i)])
        let next = run.adding ? run.base.union(range) : run.base.subtracting(range)
        if next != selected { selected = next }
    }

    var wall: some View {
        LazyVGrid(columns: columns, spacing: dense ? 1 : 2, pinnedViews: [.sectionHeaders]) {
            ForEach(sections, id: \.key) { section in
                Section {
                    ForEach(section.photos) { photo in
                        wallTile(photo)
                    }
                } header: {
                    // A floating label, as Photos pins its dates: a full-width bar stuck at the top looked abrupt.
                    HStack {
                        HStack(spacing: 6) {
                            Text(section.title).font(.system(.footnote, weight: .semibold))
                            Text(String(localized: "\(section.photos.count) 张")).font(.system(.caption2, design: .monospaced, weight: .medium))
                                .foregroundStyle(Color.labCream.opacity(0.55))
                        }
                        .foregroundStyle(Color.labCream)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .labGlass(in: Capsule())
                        .background(Color.labInk.opacity(0.35), in: Capsule())
                        Spacer()
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 12)
                }
            }
        }
        .coordinateSpace(.named("wall"))
        .gesture(SlideSelectRecognizer(enabled: selecting) { slideSelect(at: $0) } ended: { slide = nil })
    }

    func wallTile(_ photo: LibraryPhoto) -> some View {
            Group {
                // While selecting, a long press starts a slide, not the menu.
                if selecting { photoTile(photo) } else {
                photoTile(photo)
                    .contextMenu {
                        // The three used most, as a row of icons on top (as Photos does).
                        ControlGroup {
                            Button {
                                Task { @MainActor in await model.openLibraryPhoto(photo.id) }
                            } label: {
                                Label(String(localized: "编辑"), systemImage: "slider.horizontal.3")
                            }
                            Button {
                                model.toggleFavorite(photo.id)
                            } label: {
                                Label(photo.favorite ? String(localized: "取消收藏") : String(localized: "收藏"), systemImage: photo.favorite ? "heart.slash" : "heart")
                            }
                            Button { infoFor = photo.id } label: { Label(String(localized: "信息"), systemImage: "info.circle") }
                        }
                        Section {
                            recipeButtons(photo)
                        }
                        Section {
                            Menu {
                                Button { model.makeVariant(of: photo.id, clone: true) } label: {
                                    Label(String(localized: "复制当前调整"), systemImage: "square.on.square")
                                }
                                Button { model.makeVariant(of: photo.id, clone: false) } label: {
                                    Label(String(localized: "从头开始"), systemImage: "square.dashed")
                                }
                            } label: { Label(String(localized: "建立副本"), systemImage: "plus.square.on.square") }
                            if let spec = photo.double,
                               model.library.contains(where: { $0.id == spec.bottom }),
                               model.library.contains(where: { $0.id == spec.top }) {
                                Button {
                                    doubleReplacing = photo.id
                                    doubling = spec
                                } label: { Label(String(localized: "编辑多重曝光"), systemImage: "square.2.layers.3d") }
                            }
                            // A pair whose two pictures are still here can be made again: places, exposures, which is first.
                            if let spec = photo.pair,
                               model.library.contains(where: { $0.id == spec.left }),
                               model.library.contains(where: { $0.id == spec.right }) {
                                Button {
                                    pairReplacing = photo.id
                                    pairing = spec
                                } label: { Label(String(localized: "编辑双拼"), systemImage: "rectangle.split.2x1") }
                            }
                        }
                        Section {
                            Button { Task { await model.shareOriginal(photo.id) } } label: {
                                Label(String(localized: "导出原片"), systemImage: "doc.badge.arrow.up")
                            }
                        }
                        Divider()
                        Button(role: .destructive) {
                            deleteIDs = [photo.id]
                            showingDelete = true
                        } label: {
                            Label(String(localized: "删除"), systemImage: "trash")
                        }
                    }
                }
            }
            // Only while selecting (slide select needs them): every tile writing its frame into the page's state on
            // every frame of a pinch's column change re-laid the whole wall per frame, and the pinch stuttered.
            // `selecting` is part of the value, so turning selection on reports each tile once.
            .onGeometryChange(for: CGRect.self) { [tracking = selecting] in tracking ? $0.frame(in: .named("wall")) : .zero } action: { f in
                if selecting { tileFrames[photo.id] = f } else if !tileFrames.isEmpty { tileFrames = [:] }
            }
            .onDisappear { if selecting { tileFrames[photo.id] = nil } }
    }

    func photoTile(_ photo: LibraryPhoto) -> some View {
        let isSelected = selected.contains(photo.id)
        let isRecipeSource = model.recipeSourcePhotoID == photo.id
        let shape = RoundedRectangle(cornerRadius: dense ? 1 : 4, style: .continuous)

        // Square cells filled edge to edge, as Photos' default grid.
        return Color.labPanel
            .aspectRatio(1, contentMode: .fit)
            // The picture in a layer of its own: filling the square, a wide photo is wider than the tile, and the
            // label laid out in the same ZStack started off the tile's left edge (the film name was cut).
            .overlay {
                Image(uiImage: photo.thumbnail)
                    .resizable()
                    .scaledToFill()
            }
            .overlay {
                ZStack(alignment: .bottom) {
                    Group {
                        LinearGradient(colors: [.clear, .black.opacity(0.62)],
                                       startPoint: .center, endPoint: .bottom)
                        HStack(spacing: 4) {
                            if photo.isEdited {
                                Circle()
                                    .fill(Color.labRed.opacity(0.92))
                                    .frame(width: 4, height: 4)
                            }
                            if photo.captured {
                                Image(systemName: "camera.fill").font(.system(.caption2, weight: .bold)).imageScale(.small)
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            if photo.pair != nil {
                                Image(systemName: "rectangle.split.2x1.fill").font(.system(.caption2, weight: .bold)).imageScale(.small)
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            if photo.double != nil {
                                Image(systemName: "square.2.layers.3d.fill").font(.system(.caption2, weight: .bold)).imageScale(.small)
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            if photo.variantOf != nil {
                                Image(systemName: "square.on.square").font(.system(.caption2, weight: .bold)).imageScale(.small)
                                    .foregroundStyle(.white.opacity(0.8))
                                    .accessibilityLabel(String(localized: "副本"))
                            }
                            if photo.recipe.hdr == true {
                                Text("HDR").font(.system(.caption2, weight: .heavy)).foregroundStyle(Color.labRed)
                            }
                            if columnCount < 5 && !dense {
                            Text(model.shortFilmName(for: photo.recipe.filmID))
                                .font(.system(.caption2, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                                .minimumScaleFactor(0.9)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 7)
                        .padding(.bottom, 7)
                    }

                    if isSelected {
                        Color.labRed.opacity(0.10)
                    }
                }
            }
            .clipShape(shape)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)   // marks inside a tile that can be 40 pt wide
            // Being developed in the background (a camera shot): a soft mark, the wall stays usable.
            .overlay {
                if model.developingIDs.contains(photo.id) {
                    ZStack {
                        Color.black.opacity(0.3)
                        ProgressView().controlSize(.small).tint(Color.labCream)
                    }
                    .clipShape(shape)
                    .allowsHitTesting(false)
                }
            }
            .overlay {
                shape.strokeBorder(isSelected ? Color.labRed : Color.white.opacity(0.055),
                                   lineWidth: isSelected ? 2 : 1)
            }
            .overlay(alignment: .bottomTrailing) {
                if photo.favorite && !dense {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .padding(7)
                        .accessibilityLabel(String(localized: "已收藏"))
                }
            }
            .overlay(alignment: .topTrailing) {
                if selecting {
                    ZStack {
                        Circle()
                            .fill(isSelected ? Color.labRed : Color.black.opacity(0.28))
                        Circle()
                            .strokeBorder(Color.white.opacity(isSelected ? 0 : 0.72), lineWidth: 1.5)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
                    .padding(6)
                }
            }
            .overlay(alignment: .topLeading) {
                if isRecipeSource {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(.caption2, weight: .bold)).imageScale(.small)
                        Text(String(localized: "配方来源"))
                            .font(.system(.caption2, weight: .semibold))
                    }
                    .foregroundStyle(Color.white.opacity(0.82))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3).frame(minHeight: 19)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .background(Color.black.opacity(0.42), in: Capsule())
                    .overlay {
                        Capsule().stroke(Color.white.opacity(0.13), lineWidth: 1)
                    }
                    .padding(6)
                }
            }
            .contentShape(shape)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(photo.name)
            .accessibilityValue(isRecipeSource ? String(localized: "配方来源，已锁定")
                                : (isSelected ? String(localized: "已选择") : ""))
            .onTapGesture {
                if selecting {
                    guard !isRecipeSource else { return }
                    if isSelected { selected.remove(photo.id) } else { selected.insert(photo.id) }
                } else {
                    // 查看 first, as Photos does (the owner, 2026-11-17); 编辑 is in the viewer and the long-press menu.
                    viewing = Viewing(id: photo.id, ids: sections.flatMap { $0.photos.map(\.id) })
                }
            }
    }
}
