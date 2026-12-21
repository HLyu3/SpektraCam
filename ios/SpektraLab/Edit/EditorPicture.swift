//  EditorPicture.swift — the editor's picture: canvas with its overlays (eyedropper, watermarks, 局部 handles,
//  histogram, film card), the zoom / pan / hold-for-original gestures and the empty state. Split out of ContentView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

extension EditorView {
    // MARK: - the picture

    var picture: some View {
        ZStack {
            // Opening: the photo's kept develop at once, until the engine has it (then the canvas, the same picture).
            if let opening = model.openingPreview {
                Color.black
                Image(uiImage: opening).resizable().scaledToFit()
                    .overlay(alignment: .bottom) {
                        ProgressView().controlSize(.small).tint(Color.labCream).padding(.bottom, 14)
                    }
                    .zIndex(2)
            }
            if model.editor.pictureSize != nil {
                GeometryReader { proxy in
                    // Its own view: only it reads the texture, so a render redraws the canvas, not this page.
                    CanvasLayer(model: model, zoom: zoom, pan: pan)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .overlay {
                            // 白平衡's eyedropper: the tap's place on the picture (aspect-fit, unzoomed while picking).
                            if model.pickingNeutral || model.pickingRepair, let t = model.editor.pictureSize {
                                Color.white.opacity(0.001)
                                    .contentShape(Rectangle())
                                    .onTapGesture(coordinateSpace: .local) { p in
                                        let area = proxy.size
                                        let k = min(area.width / CGFloat(t.width), area.height / CGFloat(t.height))
                                        let w = CGFloat(t.width) * k, h = CGFloat(t.height) * k
                                        let at = CGPoint(x: (p.x - (area.width - w) / 2) / w, y: (p.y - (area.height - h) / 2) / h)
                                        if model.pickingRepair { model.addRepair(at: at) } else { model.pickNeutral(at: at) }
                                    }
                                    .overlay(alignment: .top) {
                                        Label(String(localized: "点一块应该是灰色或白色的地方"), systemImage: "eyedropper")
                                            .font(.footnote.weight(.semibold))
                                            .padding(.horizontal, 12).frame(height: 32)
                                            .labGlass(in: Capsule())
                                            .padding(.top, 10)
                                            .allowsHitTesting(false)
                                    }
                            }
                        }
                        .overlay {
                            if let marks = model.editor.watermarks, zoom <= 1, !model.showingOriginal,
                               let t = model.editor.pictureSize {
                                // 底片 marks are in the developed picture itself; drawn here only while being moved.
                                WatermarkOverlay(placements: editingMarks || model.editor.noFilm ? marks : marks.filter { !$0.onFilm },
                                                 shelf: model.watermarkShelf,
                                                 picture: CGSize(width: t.width, height: t.height), area: proxy.size,
                                                 edit: editingMarks ? { p in
                                                     model.edit { r in
                                                         var list = r.watermarks ?? []
                                                         if let i = list.firstIndex(where: { $0.id == p.id }) { list[i] = p }
                                                         r.watermarks = list
                                                     }
                                                 } : nil)
                            }
                        }
                        .overlay {
                            if editingLocal, zoom <= 1, !model.showingOriginal, let t = model.editor.pictureSize {
                                LocalOverlay(model: model, picture: CGSize(width: t.width, height: t.height), area: proxy.size)
                            }
                        }
                        // With the 水印 or 局部 tool open its handles take the fingers: the picture's zoom and hold stand down.
                        .simultaneousGesture(imageGestures, including: handlesOnPicture ? .subviews : .all)
                        .simultaneousGesture(pictureTapGesture)
                        .simultaneousGesture(compareGesture, including: handlesOnPicture ? .subviews : .all)
                        .onChange(of: comparing) { _, on in
                            if !on { compareEndedAt = Date() }
                            model.setShowingOriginal(on)
                        }
                        .onChange(of: model.pickingNeutral || model.pickingRepair) { _, on in
                            if on { zoom = 1; savedZoom = 1; pan = .zero; savedPan = .zero }
                        }
                }
            } else {
                emptyState
            }

            // Zoomed in: the canvas is the preview develop (Settings › 预览尺寸), soft past 1×; the export is full size.
            // At the top: at the bottom the 原图 button and undo / redo covered it. Under the histogram when it is on.
            // Small, see-through, gone after 3 s and not repeated for the photo (the owner: it was in the way).
            if zoomHint, !immersive, model.editor.pictureSize != nil {
                VStack {
                    Text(String(localized: "预览图放大略模糊，导出是全尺寸"))
                        .font(.system(.caption2, weight: .medium)).foregroundStyle(Color.labCream.opacity(0.8))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.black.opacity(0.35), in: Capsule())
                        .padding(.top, showHistogram && model.histogram != nil ? 86 : 10)
                        .padding(.horizontal, 12)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // ⋯ › 直方图: over the picture's top-left corner, out of the way of the 原图 button.
            if showHistogram, let h = model.histogram, !immersive {
                VStack {
                    HStack {
                        HistogramPlot(channels: h)
                            .frame(width: 132, height: 62)
                            .padding(12)
                            .allowsHitTesting(false)
                        Spacer()
                    }
                    Spacer()
                }
                .transition(.opacity)
            }

            if model.editor.pictureSize != nil {
                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        // The film / paper card; 无胶片 has neither (the top capsule says so).
                        if !model.editor.noFilm {
                        FilmCardText(model: model)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .labGlass(in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .allowsHitTesting(false)
                        }
                        Spacer()
                        if !immersive {
                            // Hold to see the imported photograph (also: long-press the picture).
                            Label(String(localized: "原图"), systemImage: model.showingOriginal ? "eye.fill" : "eye")
                                .font(.system(.caption2, weight: .semibold))
                                .foregroundStyle(model.showingOriginal ? Color.black : Color.labCream)
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .background(model.showingOriginal ? Color.labCream : .clear, in: Capsule())
                                .labGlassInteractive(!model.showingOriginal, in: Capsule())
                                .fixedSize()
                                .contentShape(Capsule())
                                .onLongPressGesture(minimumDuration: .infinity, maximumDistance: .infinity,
                                                    perform: {}, onPressingChanged: { model.setShowingOriginal($0) })
                                .accessibilityLabel(String(localized: "按住看原图"))
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
                .transition(.opacity)
            }

            BusyBadge(model: model)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.labInk)
    }

    func barButton(_ symbol: String, label: String, enabled: Bool = true,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Color.labCream.opacity(enabled ? 1 : 0.3))
                .frame(width: 38, height: 40)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// `@GestureState` resets itself however the touch ends, so the original never sticks.
    var compareGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($comparing) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
    }

    /// Lifting the finger after a compare is not a tap.
    var endsCompare: Bool {
        model.showingOriginal || Date().timeIntervalSince(compareEndedAt) < 0.4
    }

    var pictureTapGesture: some Gesture {
        TapGesture(count: 2)
            .onEnded {
                guard !endsCompare else { return }
                if zoom > 1 || pan != .zero {
                    withAnimation(.easeOut(duration: 0.2)) {
                        zoom = 1
                        savedZoom = 1
                        pan = .zero
                        savedPan = .zero
                    }
                } else {
                    withAnimation(.snappy(duration: 0.24)) { immersive.toggle() }
                }
            }
            .exclusively(before: TapGesture().onEnded {
                guard !endsCompare else { return }
                withAnimation(.snappy(duration: 0.24)) { immersive.toggle() }
            })
    }

    var imageGestures: some Gesture {
        SimultaneousGesture(
            MagnificationGesture()
                .onChanged { value in
                    zoom = min(max(savedZoom * value, 1), 4)
                    if zoom <= 1 { pan = .zero }
                }
                .onEnded { _ in
                    savedZoom = zoom
                    if zoom <= 1 { savedPan = .zero }
                },
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    guard zoom > 1, !model.showingOriginal else { return }
                    pan = CGSize(width: savedPan.width + value.translation.width,
                                 height: savedPan.height + value.translation.height)
                }
                .onEnded { _ in savedPan = pan }
        )
    }

    var emptyState: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(Color.labRed.opacity(0.14)).frame(width: 92, height: 92)
                Circle().stroke(Color.labRed.opacity(0.35), lineWidth: 1).frame(width: 92, height: 92)
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(.largeTitle, weight: .light))
                    .foregroundStyle(Color.labRed)
            }
            VStack(spacing: 7) {
                Text(String(localized: "这张照片没有显示出来"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.labCream)
                Text(String(localized: "回到照片墙重新打开，或查看诊断信息。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                model.closeEditor()
            } label: {
                Label(String(localized: "返回照片墙"), systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 22)
                    .frame(minHeight: 46)
                    .background(Color.labRed, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RadialGradient(colors: [Color.labRed.opacity(0.09), Color.clear],
                           center: .center, startRadius: 10, endRadius: 240)
        )
    }
}
