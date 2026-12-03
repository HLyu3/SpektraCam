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
            status.bias = 0
            aeLocked = false
            showFocus(at: layerPoint)
        }, drag: { points in
            // Up brighter, down darker: 1 EV every 90 points, within ±3 EV (the device's own limits apply too).
            guard let points else { dragFrom = nil; focusShown += 1; return }
            if focusDim { withAnimation(.easeOut(duration: 0.15)) { focusDim = false } }
            let from = dragFrom ?? status.bias
            dragFrom = from
            let ev = Float(min(max(Double(from) + Double(points) / 90, -3), 3))
            status.bias = ev
            camera.setBias(ev)
            if focusPoint == nil { focusPoint = CGPoint(x: viewfinderSize.width / 2, y: viewfinderSize.height / 2) }
        }, hold: { layerPoint, devicePoint in
            camera.lock(at: devicePoint)
            aeLocked = true
            showFocus(at: layerPoint)
        })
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
            if (filmLook && !noFilm) || front {
                FilmViewfinder(renderer: finder, active: active, opaque: front).allowsHitTesting(false)
                    .onAppear { finder.plain = !(filmLook && !noFilm) }
                    .onChange(of: filmLook && !noFilm) { _, film in finder.plain = !film }
            }
        }
        .aspectRatio(front && frontLandscape ? 4.0 / 3.0 : 3.0 / 4.0, contentMode: .fit)
        // No pinch zoom (the owner, 2026-11-16): the lens stops (0.5 · 1 · 2 · 4 · 8, native or in-sensor) are where
        // the picture is best; finer framing is the editor's crop.
        .overlay(alignment: .topLeading) {
            // The preview's look, said in words: a roll shot under 实景 still develops on its film.
            if !noFilm {
                VStack(alignment: .leading, spacing: 4) {
                    Button { filmLook.toggle() } label: {
                        HStack(spacing: 5) {
                            if baking { ProgressView().controlSize(.mini).tint(filmLook ? Color.black : Color.labCream) }
                            else { Image(systemName: filmLook ? "film" : "eye") }
                            Text(filmLook ? String(localized: "胶片预览") : String(localized: "实景预览"))
                            Image(systemName: "arrow.left.arrow.right").font(.system(size: 9, weight: .bold)).opacity(0.6)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(filmLook ? Color.black : Color.labCream)
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(filmLook ? AnyShapeStyle(Color.labCream) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    if !filmLook {
                        Text(String(localized: "取景是实景，拍出来仍是 \(model.rollTitle(roll))"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.labCream)
                            .padding(.horizontal, 8).frame(height: 20)
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                }
                .padding(10)
                .accessibilityLabel(filmLook ? String(localized: "取景显示胶片效果，点按切换到实景") : String(localized: "取景显示实景，拍出来仍套用胶卷，点按切换到胶片效果"))
            }
        }
        .overlay { if showGrid { GridLines() } }
        .overlay { if showLevel { LevelOverlay(level: level) } }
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
                    let track: CGFloat = 110
                    let y = -CGFloat(status.bias) / 3 * (track / 2)
                    ZStack {
                        VStack(spacing: 0) {
                            Rectangle().frame(width: 1, height: max(0, track / 2 + y - 11))
                            Spacer(minLength: 22)
                            Rectangle().frame(width: 1, height: max(0, track / 2 - y - 11))
                        }
                        .frame(height: track)
                        .opacity(dragFrom != nil ? 0.9 : 0.5)
                        Image(systemName: "sun.max.fill").font(.system(size: 15))
                            .offset(y: y)
                        if dragFrom != nil {
                            Text(String(format: "%+.1f", status.bias))
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .offset(x: 26, y: y)
                        }
                    }
                    .frame(width: 22, height: track)
                    .foregroundStyle(aeLocked ? Color.labRed : Color.labCream)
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
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Color.labRed, in: Capsule())
                    .padding(.top, 44)
                    .allowsHitTesting(false)
            }
        }
        .overlay(Color.black.opacity(blink ? 0.9 : 0).allowsHitTesting(false))
        .overlay(alignment: .bottom) {
            if pro { proPanel.background(.ultraThinMaterial).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .overlay(alignment: .topTrailing) {
            if !noFilm {
                // The frame counter, as a film camera's window shows it.
                Text("\(CameraBody.nextFrame)")
                    .rotationEffect(.degrees(turn))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.labRed)
                    .frame(minWidth: 30, minHeight: 26)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
                    .padding(10)
                    .accessibilityLabel(String(localized: "下一格 \(CameraBody.nextFrame)"))
            }
        }
        .clipped()
        .overlay {
            if let problem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(Color.labCream)
                    .multilineTextAlignment(.center)
                    .padding(24)
            }
        }
    }

    /// Under the picture: manual (M) at the left, the focal lengths in the middle, the front camera at the right.
    var lensDial: some View {
        HStack(spacing: 8) {
            Button { withAnimation(.snappy) { pro.toggle() } } label: {
                Text("M")
                    .font(.system(size: 14, weight: .heavy))
                    .rotationEffect(.degrees(turn))
                    .foregroundStyle(pro ? Color.black : Color.labCream)
                    .frame(width: 44, height: 44)
                    .background(pro ? Color.labRed : Color.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pro ? String(localized: "收起手动控制") : String(localized: "手动控制"))
            Spacer(minLength: 0)
            if !front {
                HStack(spacing: 2) {
                    ForEach(stops, id: \.self) { mm in
                        let on = nearestStop == mm
                        Button { aim(Double(mm)) } label: {
                            Text(lensText(on && abs(focal - Double(mm)) > 0.5 ? focal : Double(mm), selected: on))
                                .font(.system(size: on ? 14 : 12, weight: .bold, design: .monospaced))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 4)
                                .rotationEffect(.degrees(turn))
                                .foregroundStyle(on ? Color.black : Color.labCream.opacity(0.8))
                                .frame(minWidth: narrow ? 38 : 44, minHeight: 40)
                                .background(on ? Color.labRed : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "\(mm) 毫米，\(zoomText(Double(mm)))倍"))
                    }
                }
                .padding(3)
                .background(Color.white.opacity(0.07), in: Capsule())
            } else if status.frontZooms.count > 1 {
                // The front camera's framings, named against the tightest as 1× (wider is "zoomed out").
                let top = status.frontZooms.last ?? 1
                HStack(spacing: 2) {
                    ForEach(status.frontZooms, id: \.self) { z in
                        let on = abs(frontZoom - z) < 0.01
                        Button {
                            withAnimation(.snappy(duration: 0.25)) { frontZoom = z }
                            camera.rampZoom(z)
                        } label: {
                            Text(String(format: "%.1f×", z / top).replacingOccurrences(of: ".0×", with: "×"))
                                .font(.system(size: on ? 14 : 12, weight: .bold, design: .monospaced))
                                .rotationEffect(.degrees(turn))
                                .foregroundStyle(on ? Color.black : Color.labCream.opacity(0.8))
                                .frame(minWidth: 44, minHeight: 40)
                                .background(on ? Color.labRed : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Color.white.opacity(0.07), in: Capsule())
            } else {
                Text(String(localized: "前置")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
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
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.labCream)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(frontLandscape ? String(localized: "横向取景，点按改为竖向") : String(localized: "竖向取景，点按改为横向"))
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .foregroundStyle(Color.labCream)
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }
}
