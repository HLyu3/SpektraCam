//  DeckPanels.swift — building blocks for the deck's panels (ToolScroll, Note, ToggleRow, ParamRow, ChipRow) and
//  the stock and decode-curve panels. Split out of EditorDeck.swift (2026-12-03).

import SwiftUI

// MARK: - building blocks for panels

/// A tool's controls, scrolling if they outgrow the panel.
struct ToolScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(Color.labDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A panel's one large button.
struct PanelButton: View {
    let title: String
    let symbol: String
    var on = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(on ? Color.labRed.opacity(0.35) : Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.labCream)
    }
}

struct ToggleRow: View {
    let title: String
    var note: String?
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote)
                if let note { Text(note).font(.caption2).foregroundStyle(Color.labDim) }
            }
        }
        .tint(Color.labRed)
    }
}

/// A `ParamCatalog` control: a switch or a slider, written through the model.
struct ParamRow: View {
    var model: ViewModel
    let control: ParamControl
    var body: some View {
        let value = Binding(get: { model.params[control.key] ?? control.defaultValue },
                            set: { model.parameterChanged(control.key, $0) })
        if control.isToggle {
            ToggleRow(title: control.title, note: control.note,
                      isOn: Binding(get: { value.wrappedValue >= 0.5 }, set: { value.wrappedValue = $0 ? 1 : 0 }))
        } else {
            ParamSlider(control: control, title: (model.isSilverPrint ? ParamCatalog.silverTitles[control.key] : nil) ?? control.title,
                        value: value)
            if let note = control.note { Note(note) }
        }
    }
}

/// A row of choices; the chosen one is filled.
struct ChipRow: View {
    let title: String
    let options: [(String, String)]
    let selected: String
    let pick: (String) -> Void
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.footnote).lineLimit(1).fixedSize().frame(minWidth: 30, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(options, id: \.0) { value, label in
                        let on = value == selected
                        Button { pick(value) } label: {
                            Text(label)
                                .font(.system(.caption2, weight: on ? .semibold : .medium))
                                .foregroundStyle(on ? Color.black : Color.labCream)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(on ? Color.labCream : Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }
}

/// Films or papers: two rows to scroll, every stock a tap away in 全部; a silver paper's grades above.
struct StockPanel: View {
    var model: ViewModel
    let papers: Bool
    let browse: () -> Void
    @State private var comparing = false
    @Environment(\.labDeckSidebar) private var sidebar

    var body: some View {
        if papers && model.recipe.noFilm == true {
            // 无胶片 is not printed: no paper to choose.
            Text(String(localized: "无胶片：不经过相纸。选一卷胶片后，这里可以换相纸。"))
                .font(.footnote)
                .foregroundStyle(Color.labCream.opacity(0.6))
                .frame(maxWidth: .infinity, minHeight: 120)
                .padding(.horizontal, 14)
        } else if papers && model.catalog.isSlide(model.recipe.filmStock) {
            // A slide is scanned, never printed (as the Mac app): no paper to choose.
            Text(String(localized: "反转片直接扫描，不印在相纸上，所以这里没有相纸可选。换一卷负片后可以选相纸。"))
                .font(.footnote)
                .foregroundStyle(Color.labCream.opacity(0.6))
                .frame(maxWidth: .infinity, minHeight: 120)
                .padding(.horizontal, 14)
        } else {
            stockPanel
        }
    }

    @ViewBuilder private func tiles(_ stocks: [Stock], _ selected: String) -> some View {
        if !papers {
            NoFilmTile(title: String(localized: "无胶片"), detail: String(localized: "原图，不经过胶片"), on: selected.isEmpty) { model.chooseNoFilm() }
                .id("")
        }
        let recommended = papers ? StockCatalog.recommendedPapers(for: model.filmStock) : []
        ForEach(stocks) { stock in
            let usable = !papers || model.canPrint(on: stock.id)
            StockTile(stock: stock, selected: stock.id == selected, recommended: recommended.contains(stock.id)) {
                if papers { model.paperChanged(stock.id) } else { model.filmChanged(stock.id) }
            }
            .equatable()
            .disabled(!usable)
            .opacity(usable ? 1 : 0.32)
            .id(stock.id)
        }
    }

    private var stockPanel: some View {
        let stocks = papers ? model.papers : model.filmsFavouritesFirst
        let selected = papers ? (model.isPrinted(model.recipe) ? model.printStock : "") : model.recipe.noFilm == true ? "" : model.filmStock
        return VStack(spacing: 6) {
            HStack {
                if papers && model.isSilverPrint {
                    ChipRow(title: String(localized: "号数"), options: model.catalog.grades.map { ($0.name, $0.name) },
                            selected: model.paperGrade) { model.setPaperGrade($0) }
                } else {
                    // The film and the paper are named in the capsule at the top and on their own tiles: here, what they are.
                    let stock = model.catalog.stock(selected)
                    Text(stock.map { [$0.kind, $0.character].compactMap { $0 }.joined(separator: " · ") } ?? (papers ? model.currentPaperName : model.currentLookName))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.labCream)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer()
                }
                if !papers && model.recipe.noFilm != true {
                    Button { comparing = true } label: {
                        HStack(spacing: 2) {
                            Text(String(localized: "对比"))
                            Image(systemName: "square.grid.3x3.square")
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.labCream.opacity(0.8))
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "用这张照片对比全部胶片"))
                    .sheet(isPresented: $comparing, onDismiss: { model.stopFilmGrid() }) {
                        FilmGridSheet(model: model) { comparing = false }
                            .presentationDetents([.large])
                            .presentationSizing(.page)
                            .labSheetBackground()
                    }
                }
                Button(action: browse) {
                    HStack(spacing: 2) {
                        Text(String(localized: "全部 \(stocks.count)"))
                        Image(systemName: "square.grid.2x2")
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.labCream.opacity(0.8))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(papers ? String(localized: "查看全部相纸") : String(localized: "查看全部胶片"))
            }
            .padding(.horizontal, 14)
            ScrollViewReader { proxy in
                Group {
                    if sidebar {
                        // A column beside the picture: every stock in view as it scrolls down.
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) { tiles(stocks, selected) }
                                .padding(.horizontal, 14)
                                .padding(.bottom, 10)
                        }
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHGrid(rows: [GridItem(.fixed(58), spacing: 6), GridItem(.fixed(58))], spacing: 8) { tiles(stocks, selected) }
                                .padding(.horizontal, 14)
                        }
                    }
                }
                .onAppear { proxy.scrollTo(selected, anchor: .center) }
                // Chosen elsewhere (全部, a paste, an undo): brought into view. One tapped here is in view and stays put.
                .onChange(of: selected) { withAnimation(.snappy) { proxy.scrollTo(selected) } }
            }
        }
        .padding(.top, 6)
    }
}

/// The Decode curve: on the scene, before the film.
struct DecodeCurvePanel: View {
    var model: ViewModel
    @State private var channel: CurveChannel = .rgb

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 4) {
                ForEach(CurveChannel.allCases) { c in
                    Button { channel = c } label: {
                        Text(c.tab)
                            .font(.system(.caption2, weight: channel == c ? .semibold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(channel == c ? Color.labCream : Color.labDim)
                            .frame(width: 44, height: 24)
                            .background(channel == c ? Color.white.opacity(0.1) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(channel == c ? .isSelected : [])
                }
            }
            CurveEditor(curve: Binding(get: { model.sceneCurve[channel] },
                                       set: { var c = model.sceneCurve; c[channel] = $0; model.setSceneCurve(c) }),
                        tint: channel.tint)
                .frame(width: 150, height: 150)
            Note(String(localized: "作用在曝光到胶片之前：横轴是场景亮度（中灰上下各 4 档），颗粒、光晕和相纸会照常跟着变。"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
