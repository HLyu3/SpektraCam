//  CameraView+Landscape.swift — the camera's other shapes: a wide window held sideways (an iPhone Duo open, an iPad
//  landscape) and the folded Duo's outer screen. As Camera on the Duo (the owner's screenshots, 2026-12-07): the box keeps
//  its place, controls round it or floating on it; folded, the picture fills the screen. Upright wide windows use the
//  phone's layout. Menus open beside their buttons (`anchoredPanel`).

import SwiftUI

extension View {
    /// The viewfinder's shape: a fitted box of this aspect, or (nil) everything it is offered — the folded Duo's
    /// whole screen, as Camera fills it. (`aspectRatio(nil)` made a square: the preview has no size of its own.)
    @ViewBuilder func finderShape(_ ratio: CGFloat?) -> some View {
        if let ratio { aspectRatio(ratio, contentMode: .fit) } else { frame(maxWidth: .infinity, maxHeight: .infinity) }
    }

    /// A panel rising inside the picture: Liquid Glass (a dark material before iOS 26), inset from the edges.
    func finderGlass() -> some View {
        frame(maxWidth: .infinity)
            .labGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
    }

    /// A control floating over the viewfinder: the preview's UIKit gestures and hit test stay out of its frame
    /// (window coordinates, `CameraPreview(blocked:)`).
    func finderClear(_ key: String, _ controls: Binding<[String: CGRect]>) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { controls.wrappedValue[key] = $0 }
            .onDisappear { controls.wrappedValue[key] = nil }
    }
}

extension CameraView {
    /// On its side (the Duo open — a 3:4 box between wide black bars —, an iPad landscape), as Camera there: the box
    /// keeps its place and only the lens stops lie on it; everything else uses the bars (the owner, 2026-12-07).
    /// Left bar: flash · format, the preview switch, the four manual controls always shown, the open one's dial under them.
    /// Right bar: a column of ⋯ · flip · shutter · roll · last shot, and beside it the roll shelf as a vertical strip.
    var sidewaysLayout: some View {
        let boxWidth = windowSize.height * (finderLandscape ? 4.0 / 3.0 : 3.0 / 4.0)
        let bar = max(200, (windowSize.width - boxWidth) / 2)
        return HStack(spacing: 0) {
            sideSettingsBar.frame(width: bar)
            viewfinderBox()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 0) {
                if shelfOpen {
                    rollColumn
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                Spacer(minLength: 0)
                sideShutterColumn
            }
            .frame(width: bar)
            .clipped()
        }
        .foregroundStyle(Color.labCream)
        .animation(Self.stripMotion, value: shelfOpen)
        .animation(Self.stripMotion, value: pro)
        .animation(Self.stripMotion, value: proControl)
    }

    /// An iPad, either way up, as Camera there (the owner's iPad mini picture, 2026-12-07: "the UI does not change"):
    /// the picture fills the screen; a column at each side, centred, straight on the picture (no surface, a soft
    /// shadow). Left: ⋯ · flash · format and the four manual controls; a tapped control's upright slider comes out
    /// beside them, the same control puts it away. Right: flip, the shutter, the last shot and the loaded roll, whose
    /// shelf comes out beside it as a vertical strip (the owner, 2026-12-08: second columns that come and go).
    var padLayout: some View {
        ZStack {
            viewfinderBox(inner: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
            HStack(alignment: .center, spacing: 8) {
                padSettingsColumn.finderClear("left", $finderControls)
                if pro {
                    sideDial.frame(maxHeight: 360)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                        .finderClear("dial", $finderControls)
                }
                Spacer(minLength: 0)
                if shelfOpen {
                    rollColumn.frame(width: 160)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .finderClear("shelf", $finderControls)
                }
                padShutterColumn.finderClear("right", $finderControls)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 12)
            .environment(\.labBare, true)
            .shadow(color: .black.opacity(0.6), radius: 3)
            .overlay(alignment: .bottom) {
                lensDial.padding(.bottom, 20).finderClear("bottom", $finderControls)
            }
        }
        .foregroundStyle(Color.labCream)
        .animation(Self.stripMotion, value: shelfOpen)
        .animation(Self.stripMotion, value: pro)
        .animation(Self.stripMotion, value: proControl)
    }

    /// ⋯ · flash · format, then the four controls.
    var padSettingsColumn: some View {
        VStack(spacing: 14) {
            moreMenu
            flashButton
            formatMenu.lineLimit(1).fixedSize()
            VStack(spacing: 8) {
                ForEach(ProControl.allCases, id: \.self) { paramChip($0) }
            }
            .frame(width: 92)
            .padding(.top, 6)
        }
        .frame(width: 96)
    }

    /// The shutter at the middle of the right edge, flip above it, the last shot and the roll below.
    var padShutterColumn: some View {
        VStack(spacing: 14) {
            VStack(spacing: 12) {
                Spacer(minLength: 0)
                if !noFilm { frameCounter }
                flipButton
            }
            .frame(maxHeight: .infinity)
            shutterButton
            VStack(spacing: 12) {
                modeSwitch(vertical: true)
                lastShotButton
                shelfHandle(compact: true)
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(width: 96)
    }

    /// The left bar on its side: flash · format and the preview switch on top; the four manual controls in ONE column
    /// down its side, and the open one's slider standing upright to its right, still in the black bar (the owner,
    /// 2026-12-07) — up is more, as the exposure drag on the picture.
    var sideSettingsBar: some View {
        VStack(alignment: .leading, spacing: 16) {
            LabGlassGroup(spacing: 12) {
                HStack(spacing: 12) { flashButton; formatMenu.lineLimit(1).fixedSize() }
            }
            if !noFilm { previewSwitch }
            HStack(alignment: .center, spacing: 12) {
                VStack(spacing: 8) {
                    ForEach(ProControl.allCases, id: \.self) { paramChip($0) }
                }
                .frame(width: 92)
                if pro {
                    sideDial
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// The open control's slider, upright: its value on top, the slider, A (back to automatic) at the foot.
    var sideDial: some View {
        VStack(spacing: 6) {
            Live {
                Text(proValue(proControl).replacingOccurrences(of: "ISO ", with: ""))
                    .font(.system(.caption, design: .monospaced, weight: .bold))
                    .foregroundStyle(adjustManual ? Color.labRed : Color.labCream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
            }
            GeometryReader { g in
                proSliderBare(proControl)
                    .tint(Color.labRed)
                    .frame(width: g.size.height)
                    .rotationEffect(.degrees(-90))
                    .position(x: g.size.width / 2, y: g.size.height / 2)
            }
            .id(proControl)
            .frame(maxHeight: 300)
            autoSwitch(proAuto(proControl))
        }
        .frame(width: 64)
        .padding(.vertical, 8)
        .background(Color.white.opacity(bare ? 0 : 0.05), in: RoundedRectangle(cornerRadius: 14))
    }

    /// The right bar's own column: ⋯ at the top, the shutter in the middle between flip and the roll, the last shot at
    /// the foot — the shutter stays put whatever opens beside it.
    var sideShutterColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if !noFilm { frameCounter }
                moreMenu
            }
            Spacer(minLength: 0)
            flipButton
            shutterButton.padding(.vertical, 16)
            modeSwitch(vertical: true).padding(.bottom, 12)
            shelfHandle(compact: true)
            Spacer(minLength: 0)
            lastShotButton
        }
        .padding(.vertical, 12)
        .frame(width: Self.railCompact)
    }

    /// The roll shelf on its side: a vertical strip of canisters beside the shutter column, the loaded roll's name and
    /// paper under it, then 全部 and ☆.
    var rollColumn: some View {
        VStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 10) { canisters }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                }
                .clipped()
                .contentShape(Rectangle())
                .onAppear { proxy.scrollTo(roll, anchor: .center) }
                .onChange(of: roll) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
            }
            .frame(maxHeight: .infinity)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                                         .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            rollNamePaper.lineLimit(2).font(.caption2)
            HStack(spacing: 4) {
                Button { choosingRoll = true } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(.subheadline, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "全部胶卷"))
                .anchoredPanel(isPresented: $choosingRoll, anchored: true, arrowEdge: .trailing) { rollSheet.statusBarHidden(true) }
                if !roll.isEmpty { favouriteButton }
            }
        }
        .padding(.vertical, 12)
        .padding(.leading, 8)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(bare ? 0 : 0.04), in: RoundedRectangle(cornerRadius: 14))
        .padding(.vertical, 8)
    }

    /// The folded Duo, as Camera there: the picture over the whole screen (status bar strip too), flash and format at
    /// the top, the stops, panels and the two rows floating on its foot.
    var foldedLayout: some View {
        ZStack {
            viewfinderBox(inner: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                topBar.finderClear("topBar", $finderControls)
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    lensDial.padding(.bottom, 8)
                    finderPanel
                    controlRows.padding(.top, 10)
                }
                .frame(maxWidth: 600)      // an iPad upright: the foot keeps a phone's reach
                .finderClear("foot", $finderControls)
            }
        }
        .animation(.labRoom, value: shelfOpen)
        .animation(Self.stripMotion, value: pro)
        .animation(Self.stripMotion, value: paramRow)
    }

    /// Under the picture, as Camera's: 调节 · shutter · ⋯, then last shot · the roll's line (Camera's mode row) · flip.
    var controlRows: some View {
        // Sizes and spacing measured against Camera on the 17 Pro Max (2026-12-12): 48 pt side buttons and bottom row,
        // their centres 58 pt in from the edges, 96 pt between the shutter's centre and the bottom row's.
        // A narrow phone is short too: what the mode row takes comes off the space between the rows, not off the picture.
        VStack(spacing: rowGap) {
            VStack(spacing: 6) {
            modeSwitch().frame(height: Self.modeRow).sinking(cardOpen)
            HStack(spacing: 0) {
                previewToggle.sinking(cardOpen)
                Spacer(minLength: 0)
                // With a card open it stands whole on the picture's foot, as Camera's, and the stops over it: the black is all the card's
                // (the owner, 2027-01-01). The same view moved (a matched-geometry swap moved at its own pace).
                shutterButton
                    .offset(y: cardOpen ? -(Self.shutterLift + Self.modeRow + 6) : 0)
                Spacer(minLength: 0)
                adjustButton            // right of the shutter: under a right thumb (the owner, 2026-12-12)
                    .sinking(cardOpen)
            }
            .padding(.horizontal, 34)
            }
            HStack(spacing: 8) {
                HStack { lastShotButton; Spacer(minLength: 0) }.frame(maxWidth: .infinity)
                shelfHandle().layoutPriority(1)
                HStack { Spacer(minLength: 0); flipButton }.frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 34)
            .sinking(cardOpen)
        }
        .foregroundStyle(Color.labCream)
        .geometryGroup()                   // rises with the page, as `topBar`: the preview switch stood over the wall
    }

    /// 调节 and the top readout both open and close the manual controls (the owner: two ways in, the same toggle).
    func toggleAdjust() {
        withAnimation(Self.stripMotion) {
            if pro || paramRow { pro = false; paramRow = false } else { shelfOpen = false; paramRow = true }
        }
    }

    /// Camera's ƒ: raises the four manual controls inside the picture (`paramRow`); the same tap lowers them. Amber
    /// when any is set by hand.
    var adjustButton: some View {
        Live {
            let open = pro || paramRow
            let manual = ProControl.allCases.contains { cardReset($0) != nil }
            Button { toggleAdjust() } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(open ? Color.black : manual ? Color.labRed : Color.labCream)
                    .rotationEffect(.degrees(turn))
                    .frame(width: 48, height: 48)
                    .background(open ? Color.labCream : .clear, in: Circle())
                    .background(open || bare ? .clear : Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "手动调节"))
            .accessibilityAddTraits(open ? .isSelected : [])
        }
    }

    /// The width of the left column on a window held sideways.
    static let railCompact: CGFloat = 112

    /// One manual control: its name over its value; amber when set by hand, outlined while it is being adjusted.
    func paramChip(_ c: ProControl) -> some View {
        Live {
        let on = pro && proControl == c
        let manual = cardReset(c) != nil
        Button {
            withAnimation(Self.stripMotion) {
                if on { pro = false } else { proControl = c; pro = true }
            }
        } label: {
            VStack(spacing: 2) {
                Text(tr(c.rawValue))
                    .font(.system(.caption2, weight: .semibold))
                    .foregroundStyle(Color.labCream.opacity(0.6))
                // The name is already above: "ISO 400" reads "400" here.
                Text(proValue(c).replacingOccurrences(of: "ISO ", with: ""))
                    .font(.system(.footnote, design: .monospaced, weight: .semibold))
                    .foregroundStyle(manual ? Color.labRed : Color.labCream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(on ? Color.white.opacity(0.14) : Color.white.opacity(bare ? 0 : 0.05), in: RoundedRectangle(cornerRadius: 10))
            .background(Color.black.opacity(bare ? 0 : 0.45), in: RoundedRectangle(cornerRadius: 10))   // readable over the picture
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.labRed : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(on ? String(localized: "收起") : String(localized: "调整"))
        .accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    /// The control being adjusted, over the viewfinder's bottom edge: its name, A (back to automatic), its slider.
    /// How the adjust strip comes and goes (the owner, 2026-12-07: a 0.2 s slide of the whole bar felt abrupt).
    static let stripMotion = Animation.labRoom

    /// The control being adjusted (the owner, 2026-12-07: as Camera does it). Tapping a value chip turns the roll shelf
    /// into this dial, in the shelf's own place by the shutter, never over the picture; the same chip puts the shelf
    /// back. Across the screen under the viewfinder on every layout (`adjustDial`).
    var adjustManual: Bool { cardReset(proControl) != nil }

    var adjustHeading: some View {
        Live { HStack(spacing: 8) {
            Text(tr(proControl.rawValue))
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(Color.labCream.opacity(0.7))
            Text(proValue(proControl).replacingOccurrences(of: "ISO ", with: ""))
                .font(.system(.title3, design: .monospaced, weight: .bold))
                .foregroundStyle(adjustManual ? Color.labRed : Color.labCream)
                .contentTransition(.numericText())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6) }
    }

    var adjustCloseButton: some View {
        Button { withAnimation(Self.stripMotion) { pro = false } } label: {
            Image(systemName: "xmark")
                .font(.system(.footnote, weight: .bold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "收起"))
    }

    /// Across the screen: name and value over the slider, A at its left, ✕ at its right — the full width to slide in.
    var adjustDial: some View {
        VStack(spacing: 6) {
            adjustHeading.id(proControl).transition(.opacity)
            HStack(spacing: 8) {
                autoSwitch(proAuto(proControl))
                proSliderBare(proControl).tint(Color.labRed).id(proControl).transition(.opacity)
                adjustCloseButton
            }
        }
        .foregroundStyle(Color.labCream)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }

    /// The loaded roll's line under the viewfinder (Camera's mode row): its canister and name; a tap raises the shelf
    /// inside the viewfinder (`finderPanel`), the same tap lowers it; while a dial is up it brings the shelf back.
    /// `compact`: the canister and chevron only (the sideways column).
    func shelfHandle(compact: Bool = false) -> some View {
        let film = model.rollRecipe(roll, paper: rollPaper).flatMap { model.catalog.stock($0.filmStock) }
        // On the phone it goes under the card: an arrow that turned meanwhile had its glass made anew on the way, 3–5 late frames.
        let up = shelfOpen && !phoneLayout && (compact || (!pro && !paramRow))
        return Button {
            withAnimation(Self.stripMotion) {
                // Sideways (`compact`) the dial has a bar of its own: the handle only opens and closes the shelf.
                if !compact, pro || paramRow { pro = false; paramRow = false; shelfOpen = true } else { shelfOpen.toggle() }
            }
        } label: {
            HStack(spacing: 8) {
                Group {
                    if let film { StockArtwork(stock: film) } else { Image(systemName: "circle.slash").font(.system(.footnote, weight: .medium)) }
                }
                .frame(width: 20, height: 26)
                if !compact {
                    Text(model.rollTitle(roll))
                        .font(.system(.subheadline, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                // Sideways the shelf slides out to the left of the column.
                Image(systemName: compact ? (up ? "chevron.right" : "chevron.left") : up ? "chevron.down" : "chevron.up")
                    .font(.system(.caption, weight: .bold))
                    .foregroundStyle(Color.labCream.opacity(0.6))
            }
            .foregroundStyle(Color.labCream)
            .padding(.horizontal, compact ? 12 : 16)
            // Camera's mode row is 220 pt wide; a phone under 400 pt has less left beside the two buttons (68 + 2 × 56).
            .frame(minWidth: compact ? nil : min(220, windowSize.width - 180), minHeight: 48)
            // As Camera: the middle (its mode row) is glass, the round buttons round it are flat. On the iPad no surface.
            .labGlassInteractive(!bare, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((shelfOpen ? String(localized: "收起胶卷架") : String(localized: "展开胶卷架")) + " · " + model.rollTitle(roll))
    }
}

extension View {
    /// The controls under the picture while a panel rises over them: they sink and fade, and take no taps.
    func sinking(_ on: Bool) -> some View {
        opacity(on ? 0 : 1).offset(y: on ? 60 : 0).allowsHitTesting(!on).accessibilityHidden(on)
    }
}

extension CameraView {
    /// Between the shutter's row and the one under it.
    var rowGap: CGFloat { narrow ? 18 : 32 }
    /// All the black under the picture (its foot is 20 pt over these rows), less 10 pt.
    var cardHeight: CGFloat { 20 + Self.modeRow + 6 + 76 + rowGap + 48 - 10 }
    /// How far the stops rise over the picture's foot with a card: the shutter (76 pt) stands 14 pt over it, they 28 pt over the shutter.
    static let shutterLift: CGFloat = 110
    /// The row of cameras over it.
    static let modeRow: CGFloat = 34
}
