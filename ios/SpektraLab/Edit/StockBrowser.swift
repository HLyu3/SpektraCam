//  StockBrowser.swift — the 全部 grid of films / papers / recipes (`StockBrowser`, `TileFlow`), the 无胶片 tile, the
//  crop hand-over and the histogram plot. Split out of ContentView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

/// The uncropped photograph handed to the crop screen.
struct CropImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// The tile for no film: the camera's 无胶卷 roll, or the editor's 无胶片.
struct NoFilmTile: View {
    let title: String
    let detail: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "circle.slash")
                    .font(.system(.title3, weight: .medium))
                    .frame(width: 44, height: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(.caption, weight: .semibold))
                    Text(detail).font(.system(.caption2, weight: .medium))
                        .foregroundStyle(on ? Color.labRed : Color.labDim)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.labCream)
            .padding(.horizontal, 5)
            .frame(minWidth: StockTile.width, idealWidth: StockTile.width, maxWidth: .infinity, minHeight: 58, maxHeight: 58)
            .background(on ? Color.labRed.opacity(0.12) : Color.white.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(on ? Color.labRed.opacity(0.55) : Color.white.opacity(0.07), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Every film (or paper) at once, grouped by kind, so a choice needs no long scroll.
struct StockBrowser: View {
    var model: ViewModel
    let papers: Bool
    /// The camera's roll: which film is current, and where a pick goes (instead of the editor's).
    var current: String? = nil
    var pickFilm: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: SavedRecipe?
    @State private var newName = ""
    @AppStorage(Stock.orderKey) private var stockOrder = "kind"

    private var sections: [(String, [Stock])] {
        // By kind (default) or by maker — the 排列 button; `stockOrder` makes this view redraw when it changes.
        _ = stockOrder
        if papers { return Stock.grouped(model.papers) }
        let favourites = model.films.filter { model.favoriteFilms.contains($0.id) }
        return ([(String(localized: "收藏"), favourites)] + Stock.grouped(model.films)).filter { !$0.1.isEmpty }
    }

    /// A saved look: in the camera it becomes the roll, in the editor it goes on the photo.
    private func recipeTile(_ saved: SavedRecipe) -> some View {
        let on = current == saved.roll
        return Button {
            if let pickFilm { pickFilm(saved.roll) } else { model.applySavedRecipe(saved) }
            dismiss()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "wand.and.stars")
                    .font(.system(.body, weight: .medium))
                    .frame(width: 44, height: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(saved.name).font(.system(.caption, weight: .semibold)).lineLimit(2)
                    Text(model.filmName(for: saved.recipe.filmID)).font(.system(.caption2, weight: .medium))
                        .foregroundStyle(on ? Color.labRed : Color.labDim)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.labCream)
            .padding(.horizontal, 5)
            .frame(minWidth: StockTile.width, idealWidth: StockTile.width, maxWidth: .infinity, minHeight: 58, maxHeight: 58)
            .background(on ? Color.labRed.opacity(0.12) : Color.white.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(on ? Color.labRed.opacity(0.55) : Color.white.opacity(0.07), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .contextMenu {
            Button { newName = saved.name; renaming = saved } label: { Label(String(localized: "重命名"), systemImage: "pencil") }
            Button(role: .destructive) { model.deleteRecipe(saved.id) } label: { Label(String(localized: "删除配方"), systemImage: "trash") }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Not lazy: a LazyVGrid with pinned headers jumped while scrolling back up.
                TileFlow(spacing: 8, tile: StockTile.width) {
                    // The camera's roll can also be no film at all; so can the photo in the editor.
                    if !papers {
                        let plain = pickFilm != nil ? current?.isEmpty == true : model.recipe.noFilm == true
                        NoFilmTile(title: pickFilm != nil ? String(localized: "无胶卷") : String(localized: "无胶片"),
                                   detail: pickFilm != nil ? String(localized: "原始文件直接存进“照片”") : String(localized: "原图，不经过胶片"), on: plain) {
                            if let pickFilm { pickFilm("") } else { model.chooseNoFilm() }
                            dismiss()
                        }
                        .padding(.top, 8)
                    }
                    if !papers && !model.savedRecipes.isEmpty {
                        Text(String(localized: "我的配方 · \(model.savedRecipes.count)"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.labDim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                            .layoutValue(key: FullRow.self, value: true)
                        ForEach(model.savedRecipes) { saved in recipeTile(saved) }
                    }
                    ForEach(sections, id: \.0) { title, stocks in
                            Text("\(title) · \(stocks.count)")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.labDim)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                                .layoutValue(key: FullRow.self, value: true)
                            ForEach(stocks) { stock in
                                let selected = stock.id == (current ?? (papers ? (model.isPrinted(model.recipe) ? model.printStock : "")
                                    : model.recipe.noFilm == true ? "" : model.filmStock))
                                let usable = !papers || model.canPrint(on: stock.id)
                                StockTile(stock: stock, selected: selected,
                                          recommended: papers && StockCatalog.recommendedPapers(for: model.filmStock).contains(stock.id)) {
                                    if let pickFilm { pickFilm(stock.id) }
                                    else if papers { model.paperChanged(stock.id) } else { model.filmChanged(stock.id) }
                                    dismiss()
                                }
                                .disabled(!usable)
                                .opacity(usable ? 1 : 0.32)
                                .overlay(alignment: .bottomTrailing) {
                                    if !papers && model.favoriteFilms.contains(stock.id) {
                                        Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Color.labRed).padding(6)
                                    }
                                }
                                .contextMenu {
                                    if !papers {
                                        let fav = model.favoriteFilms.contains(stock.id)
                                        Button { model.toggleFavoriteFilm(stock.id) } label: {
                                            Label(fav ? String(localized: "取消收藏") : String(localized: "加入收藏"), systemImage: fav ? "star.slash" : "star")
                                        }
                                    }
                                }
                            }
                    }
                }
                .padding(.horizontal, 14)
            }
            .background(Color.labInk.ignoresSafeArea())
            .navigationTitle(pickFilm != nil ? String(localized: "装哪一卷") : papers ? String(localized: "相纸") : String(localized: "胶片"))
            .alert(String(localized: "重命名配方"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField(String(localized: "名字"), text: $newName)
                Button(String(localized: "取消"), role: .cancel) { renaming = nil }
                Button(String(localized: "好")) { if let r = renaming { model.renameRecipe(r.id, to: newName) }; renaming = nil }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(String(localized: "完成")) { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker(String(localized: "排列"), selection: $stockOrder) {
                            Text(String(localized: "按类型")).tag("kind")
                            Text(String(localized: "按品牌")).tag("brand")
                        }
                    } label: {
                        Label(stockOrder == "kind" ? String(localized: "按类型") : String(localized: "按品牌"), systemImage: "arrow.up.arrow.down")
                            .labelStyle(.titleAndIcon)
                    }
                }
            }
        }
        .tint(Color.labRed)
        .presentationDetents([.medium, .large])
    }
}

/// A view that takes a row of its own in `TileFlow` (a section header).
struct FullRow: LayoutValueKey { static let defaultValue = false }

/// Tiles left to right, wrapping; a `FullRow` view takes the whole row.
/// shortcut: lays out every tile at once, fine for the ~100 stocks there are.
struct TileFlow: Layout {
    var spacing: CGFloat = 8
    /// Tiles at least this wide, as many a row as fit and stretched to fill it; nil = every view as wide as it likes.
    var tile: CGFloat? = nil

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        return CGSize(width: width, height: place(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let spots = place(subviews, width: bounds.width).spots
        for (v, r) in zip(subviews, spots) {
            v.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: ProposedViewSize(r.size))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> (spots: [CGRect], height: CGFloat) {
        var spots: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        let even = tile.map { Self.width(of: $0, in: width, spacing: spacing) }
        for v in subviews {
            var size = v.sizeThatFits(.unspecified)
            if let even { size = v.sizeThatFits(ProposedViewSize(width: even, height: nil)); size.width = even }
            let wide = v[FullRow.self]
            if wide { size = v.sizeThatFits(ProposedViewSize(width: width, height: nil)); size.width = width }
            if x > 0 && (wide || x + size.width > width + 0.5) { x = 0; y += row + spacing; row = 0 }
            spots.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            row = max(row, size.height)
            if wide { x = 0; y += row + spacing; row = 0 } else { x += size.width + spacing }
        }
        return (spots, y + row)
    }

    /// What `tile` is stretched to when as many as fit share the row.
    static func width(of tile: CGFloat, in width: CGFloat, spacing: CGFloat) -> CGFloat {
        let n = max(1, ((width + spacing) / (tile + spacing)).rounded(.down))
        return (width - spacing * (n - 1)) / n
    }
}

/// Which stocks the browse-all grid shows.
struct BrowseStocks: Identifiable {
    let papers: Bool
    var id: Bool { papers }
}

/// The editor's histogram: red, green and blue over a dark plate, added where they overlap (white where all three are).
struct HistogramPlot: View {
    let channels: [[Float]]

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 7), with: .color(.black.opacity(0.5)))
            ctx.blendMode = .plusLighter
            let colours: [Color] = [Color(red: 1, green: 0.25, blue: 0.25), Color(red: 0.3, green: 1, blue: 0.35),
                                    Color(red: 0.3, green: 0.5, blue: 1)]
            for (c, bins) in channels.enumerated() where bins.count > 1 {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in bins.enumerated() {
                    p.addLine(to: CGPoint(x: size.width * CGFloat(i) / CGFloat(bins.count - 1),
                                          y: size.height * (1 - CGFloat(v) * 0.92)))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.closeSubpath()
                ctx.fill(p, with: .color(colours[c].opacity(0.55)))
            }
        }
        .accessibilityLabel(String(localized: "直方图"))
    }
}
