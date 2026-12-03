//  CameraView+Controls.swift — the manual (Pro) panel, the roll shelf with its canisters, and the shutter row.
//  Split out of CameraView.swift (2026-12-03).

import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

extension CameraView {
    // MARK: pro

    var proPanel: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(ProControl.allCases, id: \.self) { c in
                    Button { proControl = c } label: {
                        Text(tr(c.rawValue))
                            .font(.system(size: 12, weight: proControl == c ? .semibold : .medium))
                            .foregroundStyle(proControl == c ? Color.black : Color.labCream)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(proControl == c ? Color.labCream : Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            proSlider
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    var proSlider: some View {
        switch proControl {
        case .exposure:
            proRow(auto: nil, value: String(format: "%+.1f EV", status.bias)) {
                Slider(value: Binding(get: { Double(status.bias) },
                                      set: { status.bias = Float($0); camera.setBias(Float($0)) }),
                       in: Double(max(status.minBias, -3))...Double(min(status.maxBias, 3)), step: 0.1)
            }
        case .shutter:
            // Logarithmic: equal steps are equal stops.
            proRow(auto: status.manual ? { camera.setAutoExposure() } : nil, value: shutterText(status.shutter)) {
                Slider(value: Binding(get: { log2(max(status.shutter, 1e-6)) },
                                      set: { status.shutter = pow(2, $0); camera.setManual(shutter: pow(2, $0), iso: nil) }),
                       in: log2(status.minShutter)...log2(max(status.maxShutter, status.minShutter * 2)))
            }
        case .iso:
            proRow(auto: status.manual ? { camera.setAutoExposure() } : nil, value: "ISO \(Int(status.iso))") {
                Slider(value: Binding(get: { log2(Double(max(status.iso, 1))) },
                                      set: { status.iso = Float(pow(2, $0)); camera.setManual(shutter: nil, iso: Float(pow(2, $0))) }),
                       in: log2(Double(status.minISO))...log2(Double(max(status.maxISO, status.minISO * 2))))
            }
        case .white:
            proRow(auto: status.wbLocked ? { camera.setTemperature(nil) } : nil, value: "\(Int(status.temperature)) K") {
                Slider(value: Binding(get: { Double(status.temperature) },
                                      set: { status.temperature = Float($0); camera.setTemperature(Float($0)) }),
                       in: 2500...9000, step: 50)
            }
        }
    }

    /// A control row: the "A" switch (lit while automatic; tapping it while manual goes back to auto).
    func proRow<S: View>(auto: (() -> Void)?, value: String, @ViewBuilder slider: () -> S) -> some View {
        HStack(spacing: 10) {
            Button { auto?() } label: {
                Text("A")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(auto == nil ? Color.black : Color.labCream)
                    .frame(width: 34, height: 34)
                    .background(auto == nil ? Color.labCream : Color.clear, in: Circle())
                    .overlay(Circle().stroke(Color.labCream, lineWidth: 1.5))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(auto == nil ? String(localized: "自动") : String(localized: "恢复自动"))
            slider().tint(Color.labRed)
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.labCream)
                .frame(width: 66, alignment: .trailing)
        }
    }

    // MARK: roll and shutter

    /// The rolls as canisters on a shelf: no film, the saved recipes, the films (favourites first). The loaded one
    /// is lit and named underneath, with what it prints on; the grid at the end opens every roll.
    var rollCarousel: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            canister(id: "", on: roll.isEmpty) {
                                Image(systemName: "circle.slash").font(.system(size: 16, weight: .medium))
                            }
                            // Saved combinations first: their film's canister, a star in the corner.
                            ForEach(model.savedRecipes) { saved in
                                canister(id: saved.roll, on: saved.roll == roll) {
                                    if let film = model.catalog.stock(saved.recipe.filmStock) {
                                        StockArtwork(stock: film)
                                            .overlay(alignment: .topTrailing) {
                                                Image(systemName: "star.fill").font(.system(size: 8))
                                                    .foregroundStyle(Color.labRed)
                                                    .padding(2).background(Color.labInk, in: Circle())
                                                    .offset(x: 3, y: -3)
                                            }
                                    } else {
                                        Image(systemName: "wand.and.stars").font(.system(size: 16, weight: .medium))
                                    }
                                }
                                .contextMenu {
                                    Button { renaming = saved; comboName = saved.name } label: { Label(String(localized: "重命名"), systemImage: "pencil") }
                                    Button(role: .destructive) {
                                        if roll == saved.roll { roll = saved.recipe.filmStock }
                                        model.deleteRecipe(saved.id)
                                    } label: { Label(String(localized: "删除组合"), systemImage: "trash") }
                                }
                            }
                            ForEach(model.filmsFavouritesFirst) { film in
                                canister(id: film.id, on: film.id == roll) { StockArtwork(stock: film) }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                    }
                    .onAppear { proxy.scrollTo(roll, anchor: .center) }
                    .onChange(of: roll) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
                }
                Button { choosingRoll = true } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.labCream)
                        .frame(width: 44, height: 50)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "全部胶卷"))
            }
            VStack(spacing: 1) {
                Text(roll.isEmpty ? String(localized: "无胶卷") : model.rollTitle(roll))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.labCream)
                // A film roll's paper is chosen here (the 相纸 chip) (the default paper, also in Settings); 推荐 marks its classic pairs.
                if !roll.isEmpty, !roll.hasPrefix("recipe:"), !model.catalog.isMonochrome(roll), !model.catalog.isSlide(roll) {
                    let recommended = StockCatalog.recommendedPapers(for: roll)
                    let film = roll
                    PaperMenu(film: film, title: rollSubtitle,
                              current: model.rollRecipe(roll, paper: rollPaper)?.printStock ?? "",
                              papers: model.papers.filter { !$0.monochrome }.map { PaperMenu.Item(id: $0.id, name: $0.name) },
                              recommended: recommended,
                              pick: { id in
                                  // A recommended paper becomes this film's paper from now on; another, this visit only.
                                  if recommended.contains(id) { UserDefaults.standard.set(id, forKey: StockCatalog.filmPaperKey(film)) }
                                  paperPick = (film, id)
                              },
                              save: {
                                  if let look = model.rollRecipe(roll, paper: rollPaper) {
                                      comboName = "\(model.shortFilmName(for: look.filmStock)) · \(model.shortFilmName(for: look.printStock))"
                                      savingCombo = true
                                  }
                              })
                    .equatable()
                } else {
                    Text(rollSubtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            // Clear of the star at the edge, whatever the paper's name and the phone's width.
            .padding(.horizontal, 60)
            // Name and paper centred on the screen; the star at the row's edge, out of the way of the symmetry.
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                if !roll.isEmpty { favouriteButton.padding(.trailing, 14) }
            }
        }
    }

    /// The combination on now (a saved one, or a film on a paper that one was saved as).
    var currentCombination: SavedRecipe? {
        if roll.hasPrefix("recipe:") { return model.savedRecipes.first { $0.roll == roll } }
        guard let look = model.rollRecipe(roll, paper: rollPaper) else { return nil }
        return model.savedRecipes.first { $0.recipe.filmStock == look.filmStock && $0.recipe.printStock == look.printStock }
    }

    /// One tap keeps the film + paper on now as a favourite combination (first on the shelf); on a favourite, takes
    /// it off again.
    var favouriteButton: some View {
        let saved = currentCombination
        return Button {
            if let saved {
                if roll == saved.roll { roll = saved.recipe.filmStock }
                model.deleteRecipe(saved.id)
            } else if let look = model.rollRecipe(roll, paper: rollPaper) {
                roll = model.saveCombination(look, named: "").roll
            }
        } label: {
            Image(systemName: saved != nil ? "star.fill" : "star")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(saved != nil ? Color.labRed : Color.labCream.opacity(0.8))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(saved != nil ? String(localized: "取消收藏这个组合") : String(localized: "收藏这个胶卷和相纸的组合"))
    }

    func canister<V: View>(id: String, on: Bool, @ViewBuilder face: () -> V) -> some View {
        Button { roll = id } label: {
            face()
                .frame(width: 34, height: 44)
                .rotationEffect(.degrees(turn))
                .foregroundStyle(Color.labCream.opacity(0.8))
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? Color.labRed : .clear, lineWidth: 2))
                .scaleEffect(on ? 1.12 : 1)
                .opacity(on ? 1 : 0.7)
                .animation(.snappy(duration: 0.2), value: on)
        }
        .buttonStyle(.plain)
        .id(id)
        .accessibilityLabel(id.isEmpty ? String(localized: "无胶卷") : model.rollTitle(id))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    var shutterRow: some View {
        HStack {
            ZStack {
                if let last {
                    Image(uiImage: last).resizable().scaledToFill()
                } else {
                    EmptyFilmMark()
                }
                if pending > 0 { ProgressView().tint(.white) }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .rotationEffect(.degrees(turn))
            .overlay(alignment: .topTrailing) {
                if shot > 0 {
                    Text("\(shot)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.labRed, in: Capsule())
                        .offset(x: 6, y: -6)
                }
            }
            .overlay(alignment: .bottom) {
                if model.developPending > 0 {
                    Text(String(localized: "冲洗中 \(model.developPending)"))
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.black)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.labCream, in: Capsule())
                        .fixedSize()
                        .offset(y: 14)
                } else if last == nil {
                    Text(String(localized: "底片"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.labCream.opacity(0.7))
                        .fixedSize()
                        .offset(y: 15)
                }
            }
            // Back to the library, shot or not (the tab bar's camera returns to 底片).
            .onTapGesture { leave() }
            // Long press: the last shot in the library — open it in the editor, or delete it.
            .contextMenu {
                if let latest = latestShot {
                    Button {
                        leave()
                        Task { @MainActor in await model.openLibraryPhoto(latest.id) }
                    } label: { Label(String(localized: "打开编辑"), systemImage: "slider.horizontal.3") }
                    Button(role: .destructive) { deletingLast = true } label: { Label(String(localized: "删除刚拍的这张"), systemImage: "trash") }
                }
                Button { leave() } label: { Label(String(localized: "回到图库"), systemImage: "photo.stack") }
            }
            .accessibilityLabel(String(localized: "回到图库"))
            .accessibilityLabel(model.developPending > 0 ? String(localized: "回到照片墙，冲洗中 \(model.developPending) 张") : String(localized: "回到照片墙"))
            Spacer()
            Button(action: shoot) {
                ZStack {
                    Circle().stroke(Color.labCream, lineWidth: 4).frame(width: 76, height: 76)
                    Circle().fill(Color.labCream).frame(width: 62, height: 62)
                    Circle().fill(Color.labRed).frame(width: 10, height: 10).opacity(noFilm ? 0 : 1)
                        .scaleEffect(blink ? 0.85 : 1)
                }
            }
            .buttonStyle(.plain)
            .disabled(!ready)
            .accessibilityLabel(String(localized: "拍摄"))
            Spacer()
            Button {
                front.toggle()
                if front, let f = camera.frontLens { frontZoom = 1; camera.use(f.device) }
                else { lens = nil; aim(focal) }      // back to the back camera at the focal length it had
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 17, weight: .semibold))
                    .rotationEffect(.degrees(turn))
                    .foregroundStyle(Color.labCream)
                    .frame(width: 52, height: 52)
                    .background(Color.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(camera.frontLens == nil)
            .accessibilityLabel(String(localized: "切换前后摄像头"))
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
    }

    func cycleFlash() {
        let all = CameraController.Flash.allCases
        let i = all.firstIndex { $0.rawValue == flash } ?? 0
        flash = all[(i + 1) % all.count].rawValue
    }

    func shutterText(_ s: Double) -> String {
        guard s > 0 else { return "" }
        return s >= 0.5 ? String(format: "%.1f s", s) : "1/\(Int((1 / s).rounded())) s"
    }
}
