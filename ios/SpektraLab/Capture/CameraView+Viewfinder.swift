//  CameraView+Viewfinder.swift — the viewfinder (preview, film look, overlays, the exposure / focus gesture layer)
//  and the lens dial. Split out of CameraView.swift (2026-12-03).

import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

extension CameraView {
    // MARK: the picture

    /// The focus box at a new point: drawn larger at once, then settling to size (Camera's landing).
    func showFocus(at p: CGPoint) {
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) { focusPoint = p; focusPop = true; focusDim = false }
        focusShown += 1
        DispatchQueue.main.async { withAnimation(.spring(duration: 0.3, bounce: 0.2)) { focusPop = false } }
    }

    var viewfinder: some View {
        CameraPreview(session: camera.session, tap: { layerPoint, devicePoint in
            camera.focus(at: devicePoint)          // also back to no exposure bias, as Camera does
            meter.bias = 0
            aeLocked = false
            showFocus(at: layerPoint)
        }, drag: { points in
            // Up brighter, down darker: 1 EV every 90 points, within ±3 EV (the device's own limits apply too).
            guard let points else { dragFrom = nil; focusShown += 1; return }
            if focusDim { withAnimation(.labChoice) { focusDim = false } }
            let from = dragFrom ?? meter.bias
            dragFrom = from
            let ev = Float(min(max(Double(from) + Double(points) / 90, -3), 3))
            meter.bias = ev
            camera.setBias(ev)
            if focusPoint == nil { focusPoint = CGPoint(x: viewfinderSize.width / 2, y: viewfinderSize.height / 2) }
        }, hold: { layerPoint, devicePoint in
            camera.lock(at: devicePoint)
            aeLocked = true
            showFocus(at: layerPoint)
        }, pinch: { scale in
            // Pinch to zoom, as in Camera (the owner, 2026-12-12), within the stop's own range (`handZoom`).
            guard let scale, !front else { dialFrom = nil; return }
            let start = dialFrom ?? focal
            dialFrom = start
            handZoom(start * Double(scale))
        }, blocked: finderControls.map { key, at in key == "bottom" && cardOpen ? at.union(at.offsetBy(dx: 0, dy: -Self.shutterLift)) : at }, fit: videoMode)
        // Another lens: its focus is its own (`CameraController.swap`), no box or 锁定 from the last one.
        .onChange(of: "\(front)|\(lens ?? "")") { _, _ in aeLocked = false; focusPoint = nil }
        .scaleEffect(finderZoom)      // only the picture: the level, grid and focus box keep their size
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewfinderSize = $0 }
        // As Camera: the box dims after a moment, and goes a while later unless a drag holds it or AE/AF is locked
        // (it vanished at once after 1.6 s, which read as a flash).
        .task(id: focusShown) {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, dragFrom == nil else { return }
            withAnimation(.easeOut(duration: 0.4)) { focusDim = true }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, dragFrom == nil, !aeLocked else { return }
            withAnimation(.easeOut(duration: 0.4)) { focusPoint = nil }
        }
        // The front camera always draws through it (plain under 实景 / no film): the preview layer squashed its square sensor.
        .overlay {
            if (filmLook && !noFilm) || front || flipping || handingOver {
                FilmViewfinder(renderer: finder, active: active, opaque: front || flipping || handingOver).allowsHitTesting(false)
                    .scaleEffect(finderZoom)
                    .onAppear { finder.plain = !(filmLook && !noFilm) }
                    .onChange(of: filmLook && !noFilm) { _, film in finder.plain = !film }
            }
        }
        .finderShape(fullScreen ? nil : (finderLandscape ? 4.0 / 3.0 : 3.0 / 4.0))   // folded Duo, iPad: the whole screen
        .clipped()
        .overlay(alignment: .topLeading) {
            // The preview's look, said in words: a roll shot under 实景 still develops on its film. On the iPad the
            // switch lies on the picture; elsewhere it is in the top bar or the left bar (no hint line: the viewfinder stays clear).
            if !noFilm {
                if bare {
                    previewSwitch.padding(10).finderClear("top", $finderControls)
                }
            }
        }
        .overlay(alignment: .top) { previewNote }
        .task(id: previewNoteTick) {
            guard previewNoteTick > 0 else { return }
            withAnimation(.labChoice) { previewNoteShown = true }
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.4)) { previewNoteShown = false }
        }
        .overlay { if showGrid, problem == nil { GridLines() } }
        .overlay { if showLevel, problem == nil { LevelOverlay(level: level) } }
        .overlay {
            if let focusPoint {
                // The focus box with Camera's sun beside it: the exposure the drag sets.
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(aeLocked ? Color.labRed : Color.labCream, lineWidth: 1.5)
                        .frame(width: 70, height: 70)
                        .scaleEffect(focusPop ? 1.4 : 1)
                    // Camera's exposure track: a line beside the box, the sun on it at the exposure (±3 EV over its
                    // length), the line broken where the sun sits.
                    Live {
                    let track: CGFloat = 110
                    let y = -CGFloat(meter.bias) / 3 * (track / 2)
                    ZStack {
                        VStack(spacing: 0) {
                            Rectangle().frame(width: 1, height: max(0, track / 2 + y - 11))
                            Spacer(minLength: 22)
                            Rectangle().frame(width: 1, height: max(0, track / 2 - y - 11))
                        }
                        .frame(height: track)
                        .opacity(dragFrom != nil ? 0.9 : 0.5)
                        Image(systemName: "sun.max.fill").font(.system(.subheadline))
                            .offset(y: y)
                        if dragFrom != nil {
                            Text(String(format: "%+.1f", meter.bias))
                                .font(.system(.caption2, weight: .semibold).monospacedDigit())
                                .offset(x: 26, y: y)
                        }
                    }
                    .frame(width: 22, height: track)
                    .foregroundStyle(aeLocked ? Color.labRed : Color.labCream)
                    }
                }
                .offset(x: 14)
                .opacity(focusDim ? 0.45 : 1)
                .position(focusPoint)
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            if aeLocked {
                Text(String(localized: "AE/AF 锁定"))
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Color.labRed, in: Capsule())
                    .padding(.top, 44)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if let countdown {
                Text("\(countdown)")
                    .font(.system(size: 120, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 12)
                    .contentTransition(.numericText(countsDown: true))
                    .rotationEffect(.degrees(turn))
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(Color.black.opacity(blink ? 0.9 : 0).allowsHitTesting(false))
        .clipped()
        .overlay {
            if let problem {
                VStack(spacing: 16) {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(Color.labCream)
                        .multilineTextAlignment(.center)
                    if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                        Button(String(localized: "打开设置")) {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.labRed)
                        .frame(minWidth: 120, minHeight: 44)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                        .finderClear("problem", $finderControls)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.labInk.opacity(0.72))      // over the frozen last frame
            }
        }
    }

    /// 胶片预览 / 实景预览, with a line under 实景 naming the roll the shot still develops on.
    var previewSwitch: some View {
        VStack(alignment: .leading, spacing: 4) {
            previewButton()
            if !filmLook { previewHint }
        }
    }

    /// The switch itself; `compact` (the top bar) drops the arrows.
    func previewButton(compact: Bool = false) -> some View {
        Button { filmLook.toggle() } label: {
            HStack(spacing: 5) {
                if baking { ProgressView().controlSize(.mini).tint(filmLook ? Color.black : Color.labCream) }
                else { Image(systemName: filmLook ? "film" : "eye") }
                Text(filmLook ? String(localized: "胶片预览") : String(localized: "实景预览"))
                if !compact {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 9, weight: .bold)).opacity(0.6)
                }
            }
            .font(.system(.caption, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(filmLook ? Color.black : Color.labCream)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(filmLook ? Color.labCream : .clear, in: Capsule())
            .labGlassInteractive(!filmLook, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(filmLook ? String(localized: "取景显示胶片效果，点按切换到实景") : String(localized: "取景显示实景，拍出来仍套用胶卷，点按切换到胶片效果"))
    }

    /// Under the picture, left of the shutter (调节 is on the right): film / real preview as one round button (the words read in VoiceOver).
    @ViewBuilder var previewToggle: some View {
        if noFilm {
            Color.clear.frame(width: 48, height: 48)
        } else {
            Button {
                filmLook.toggle()
                previewNoteTick += 1
            } label: {
                Group {
                    if baking { ProgressView().controlSize(.small).tint(filmLook ? Color.black : Color.labCream) }
                    else { Image(systemName: filmLook ? "film" : "eye").font(.system(.callout, weight: .semibold)) }
                }
                .rotationEffect(.degrees(turn))
                .foregroundStyle(filmLook ? Color.black : Color.labCream)
                .frame(width: 48, height: 48)
                .background(filmLook ? Color.labCream : .clear, in: Circle())
                .background(filmLook || bare ? .clear : Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(filmLook ? String(localized: "取景显示胶片效果，点按切换到实景") : String(localized: "取景显示实景，拍出来仍套用胶卷，点按切换到胶片效果"))
        }
    }

    /// Over the viewfinder's top for 2.5 s after the round switch is tapped: what the picture now shows.
    @ViewBuilder var previewNote: some View {
        if previewNoteShown, !noFilm, !bare, !sideways {
            Text(filmLook ? String(localized: "胶片预览：取景显示 \(model.rollTitle(roll)) 的效果")
                          : String(localized: "实景预览：拍出来仍是 \(model.rollTitle(roll))"))
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(Color.labCream)
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 12).frame(height: 30)
                .labGlassNote(in: Capsule())
                .padding(.top, 10)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }

    var previewHint: some View {
        Text(String(localized: "取景是实景，拍出来仍是 \(model.rollTitle(roll))"))
            .font(.system(.caption2, weight: .medium))
            .foregroundStyle(Color.labCream)
            .padding(.horizontal, 8).frame(height: 20)
            .labGlassNote(in: Capsule())
    }

    /// The frame counter, as a film camera's window shows it.
    var frameCounter: some View {
        Text("\(CameraBody.nextFrame)")
            .rotationEffect(.degrees(turn))
            .font(.system(.caption, design: .monospaced, weight: .bold))
            .foregroundStyle(Color.labRed)
            .frame(minWidth: 30, minHeight: 26)
            .labGlass(in: RoundedRectangle(cornerRadius: 6))
    }

    static let stopSlot: CGFloat = 48
    static let stopGap: CGFloat = 4
    /// The row slides so the chosen stop stands in the middle (as Camera's zoom row does).
    static func stopShift(_ index: Int?, of count: Int) -> CGFloat {
        guard let index else { return 0 }
        return (CGFloat(count - 1) / 2 - CGFloat(index)) * (stopSlot + stopGap)
    }

    /// Under the picture: the focal lengths in the middle, the front camera's framing turn at the right.
    var lensDial: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 44, height: 44)    // balances the framing-turn slot on the right: the stops stay centred
            Spacer(minLength: 0)
            if !front {
                HStack(spacing: Self.stopGap) {
                    ForEach(stops, id: \.self) { mm in
                        let on = nearestStop == mm
                        Button { glide(to: Double(mm)) } label: {
                            Text(lensText(on && abs(focal - Double(mm)) > 0.5 ? focal : Double(mm), selected: on))
                                .font(.system(on ? .subheadline : .caption, design: .monospaced, weight: .bold))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 4)
                                .rotationEffect(.degrees(turn))
                                .modifier(LensStop(on: on))
                        }
                        .buttonStyle(.plain)
                        .frame(width: Self.stopSlot, height: 44)
                        .accessibilityLabel(String(localized: "\(mm) 毫米，\(zoomText(Double(mm)))倍"))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .offset(x: Self.stopShift(stops.firstIndex(of: nearestStop ?? -1), of: stops.count))
                .animation(.labChoice, value: nearestStop)
                .opacity(zoomReadoutShown ? 0.001 : 1)        // the dial stands over them; the drag stays on them
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                // Stepless zoom, as Camera's dial: a drag along the stops, left to zoom in (one doubling every 90 pt).
                // A tap with no travel still reaches the stop's button.
                .highPriorityGesture(DragGesture(minimumDistance: 12).onChanged { v in
                    let start = dialFrom ?? focal
                    dialFrom = start
                    handZoom(start * pow(2, -Double(v.translation.width) / ZoomDial.pointsPerDoubling))
                }.onEnded { _ in dialFrom = nil }, isEnabled: true)
                .sensoryFeedback(.impact(weight: .light, intensity: 0.8), trigger: stopTick) { _, _ in haptics }
            } else if status.frontZooms.count > 1 {
                // The front camera's framings, named against the tightest as 1× (wider is "zoomed out").
                let top = status.frontZooms.last ?? 1
                HStack(spacing: Self.stopGap) {
                    ForEach(status.frontZooms, id: \.self) { z in
                        let on = abs(frontZoom - z) < 0.01
                        Button {
                            withAnimation(.labChoice) { frontZoom = z }
                            camera.rampZoom(z)
                        } label: {
                            Text(String(format: "%.1f×", z / top).replacingOccurrences(of: ".0×", with: "×"))
                                .font(.system(on ? .subheadline : .caption, design: .monospaced, weight: .bold))
                                .rotationEffect(.degrees(turn))
                                .modifier(LensStop(on: on))
                        }
                        .buttonStyle(.plain)
                        .frame(width: Self.stopSlot, height: 44)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .offset(x: Self.stopShift(status.frontZooms.firstIndex { abs(frontZoom - $0) < 0.01 }, of: status.frontZooms.count))
                .animation(.labChoice, value: frontZoom)
            } else {
                Text(String(localized: "前置")).font(.system(.caption, weight: .semibold)).foregroundStyle(Color.labDim)
            }
            Spacer(minLength: 0)
            if front && status.turnsFraming {
                // Portrait or landscape without turning the phone (the front camera's square sensor).
                Button {
                    // As Camera turns it: the last picture held and blurred, the box takes its new shape at once (an
                    // animated box carried the grid and level along — a double picture), and the live picture comes
                    // back, unblurring, once the sensor's frames have the new shape and its blend of old and new is over.
                    guard !turningFrame else { return }
                    turningFrame = true
                    finder.beginTurn()
                    var still = Transaction(); still.disablesAnimations = true
                    withTransaction(still) { frontLandscape.toggle() }
                    camera.setFrontLandscape(frontLandscape)
                    let want = frontLandscape
                    Task { @MainActor in
                        for _ in 0..<40 where finder.newestIsLandscape != want {
                            try? await Task.sleep(for: .milliseconds(25))
                        }
                        try? await Task.sleep(for: .milliseconds(450))
                        finder.endTurn()
                        turningFrame = false
                    }
                } label: {
                    Image(systemName: frontLandscape ? "rectangle" : "rectangle.portrait")
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(Color.labCream)
                        .frame(width: 44, height: 44)
                        .labGlassInteractive(in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(frontLandscape ? String(localized: "横向取景，点按改为竖向") : String(localized: "竖向取景，点按改为横向"))
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .foregroundStyle(Color.labCream)
        .padding(.horizontal, 12)
        // Camera's dial, rising from the viewfinder's foot (8 pt under this row) across the box's whole width.
        .overlay(alignment: .bottom) {
            if zoomReadoutShown && !front {
                GeometryReader { g in
                    let h = g.size.width * 0.36
                    ZoomDial(focal: focal,
                             range: lensRange ?? focal...focal,
                             stops: base.map { [$0] } ?? [], lenses: camera.lenses.map { Double($0.millimetres) },
                             label: { zoomText($0) })
                        .frame(width: g.size.width, height: h)
                        .allowsHitTesting(false)          // it lay over the stops for 1.2 s after a drag and ate their taps
                        // down to the box's foot, 8 pt under this row, or to the shutter's while a card is open
                        .offset(y: g.size.height - h + 8 + (cardOpen ? Self.shutterLift : 0))
                }
                .transition(.opacity.combined(with: .offset(y: 30)))
            }
        }
        .animation(.labChoice, value: zoomReadoutShown)
        .task(id: dialFrom == nil) {
            // Shown at once while a hand zooms; gone a moment after it lets go.
            if dialFrom != nil { zoomReadoutShown = true; return }
            try? await Task.sleep(for: .milliseconds(1200))
            if !Task.isCancelled { zoomReadoutShown = false }
        }
    }
}

/// One focal stop over the picture, as Camera draws them: no tray and no disc behind the others (a soft shadow keeps
/// them readable on a bright scene); only the chosen one sits on a dark disc, amber with an amber ring.
struct LensStop: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content
            .foregroundStyle(on ? Color.labRed : Color.white)
            .shadow(color: .black.opacity(on ? 0 : 0.6), radius: 2)
            .padding(.horizontal, 4)
            .frame(minWidth: 40, minHeight: 40)
            .background(Color.black.opacity(on ? 0.55 : 0), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.labRed.opacity(on ? 0.8 : 0), lineWidth: 1.5) }
            .animation(.labChoice, value: on)
    }
}
