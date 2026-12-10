//  FilmGridSheet.swift — 胶片 › 对比: every film on the open frame. Split out of EditorDeck.swift (2026-12-03).

import SwiftUI

/// 胶片 › 对比: this photo through every film, on each film's own paper, in a grid by maker; a tap takes the film.
struct FilmGridSheet: View {
    var model: ViewModel
    let close: () -> Void
    @Environment(\.labWindowWidth) private var windowWidth

    var body: some View {
        let groups = Stock.grouped(model.films)
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups, id: \.0) { group in
                        Section {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: LabLayout.isWide(windowWidth) ? 150 : 104), spacing: 8)], spacing: 10) {
                                ForEach(group.1) { card($0) }
                            }
                            .padding(.horizontal, 12)
                        } header: {
                            Text(group.0).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 14).padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.labInk.opacity(0.95))
                        }
                    }
                }
                .padding(.bottom, 20)
            }
            .navigationTitle(String(localized: "对比胶片"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if model.filmGridRunning {
                        Text(String(localized: "冲洗中 \(model.filmGrid.count)/\(model.films.count)"))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button(String(localized: "完成"), action: close) }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.startFilmGrid() }
    }

    private func card(_ stock: Stock) -> some View {
        let on = stock.id == model.filmStock && model.recipe.noFilm != true
        return Button {
            model.filmChanged(stock.id)
            close()
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    Color.labPanel
                    if let image = model.filmGrid[stock.id] {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Color.labRed : Color.clear, lineWidth: 2))
                Text(stock.name.replacingOccurrences(of: stock.brand + " ", with: ""))
                    .font(.caption2)
                    .foregroundStyle(on ? Color.labCream : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .buttonStyle(.plain)
    }
}
