//  EditorLeafViews.swift — small views that each read one thing (texture, state, names, undo), so a render or a
//  slider tick redraws them and not the editor page; and `MetalCanvas`, the engine's MTKView. Split out of ContentView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

// MARK: - the engine's canvas

/// The engine's texture, drawn. `MTKView` is paused with an explicit
/// `draw()`: the app draws when a render lands, not sixty times a second.
// MARK: - small views that each read one thing, so the editor page is not redrawn for it

/// The canvas: reads the rendered texture, rebuilt on each render (MTLTexture is not Hashable; the engine's progress
/// id tells SwiftUI the picture changed).
struct CanvasLayer: View {
    var model: ViewModel
    let zoom: CGFloat
    let pan: CGSize
    var body: some View {
        MetalCanvas(renderer: model.renderer, texture: model.renderedTexture, zoom: zoom, pan: pan)
            .id(model.renderIdentity)
    }
}

/// The top bar's film / paper names (they read the recipe).
struct LookCapsuleText: View {
    var model: ViewModel
    var body: some View {
        VStack(spacing: 1) {
            Text(model.currentLookName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.labCream)
            Text(model.editor.noFilm ? String(localized: "原图，不经过胶片") : model.currentPaperName)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color.secondary.opacity(0.78))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.editor.noFilm ? String(localized: "无胶片，原图")
                            : String(localized: "当前胶片 \(model.currentLookName)，相纸 \(model.currentPaperName)"))
    }
}

/// The picture's film / paper / gate card.
struct FilmCardText: View {
    var model: ViewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("[\(model.currentFilmName)]")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.labCream.opacity(0.94))
                .lineLimit(1)
            HStack(spacing: 5) {
                Text(model.currentPaperName)
                    .lineLimit(1)
                if model.filmBorderEnabled {
                    Text("·")
                    Text(model.selectedGate.title)
                    if model.stripOrientation != .automatic {
                        Text("·")
                        Text(model.stripOrientation.title)
                    }
                }
            }
            .font(.system(size: 8, weight: .medium, design: .rounded))
            .foregroundStyle(Color.labCream.opacity(0.55))
        }
    }
}

/// Reading / rendering, from `state`, which flips on every render.
struct BusyBadge: View {
    var model: ViewModel
    var body: some View {
        if model.state == .rendering || model.state == .importing || model.exporting {
            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.mini)
                Text(model.state == .importing ? String(localized: "读取中") : String(localized: "渲染中"))
                    .font(.caption2.weight(.medium))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1)
            }
            .padding(.top, 12)
            .frame(maxHeight: .infinity, alignment: .top)
            .transition(.opacity)
        }
    }
}

/// Undo / redo, off while a render or export runs.
struct UndoButtons: View {
    var model: ViewModel
    var body: some View {
        let busy = model.state == .rendering || model.state == .importing || model.exporting
        HStack(spacing: 0) {
            button("arrow.uturn.backward", String(localized: "撤销"), model.canUndo && !busy) { model.undo() }
            button("arrow.uturn.forward", String(localized: "重做"), model.canRedo && !busy) { model.redo() }
        }
    }
    private func button(_ symbol: String, _ label: String, _ enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.labCream.opacity(enabled ? 1 : 0.3))
                .frame(width: 38, height: 40)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

struct MetalCanvas: UIViewRepresentable {
    let renderer: CanvasRenderer?
    let texture: MTLTexture?
    let zoom: CGFloat
    let pan: CGSize

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = renderer?.device
        view.colorPixelFormat = .rgba16Float      // the renderer's pipeline; past 1 only under Enable HDR
        view.framebufferOnly = true
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.delegate = context.coordinator
        renderer?.redraw = { [weak view] in view?.setNeedsDisplay() }
        view.backgroundColor = UIColor(red: 0.071, green: 0.071, blue: 0.075, alpha: 1)
        view.clearColor = MTLClearColor(red: 0.071, green: 0.071, blue: 0.075, alpha: 1)
        view.contentMode = .scaleAspectFit
        // The engine writes sRGB transfer-encoded values, matching the
        // macOS host. Tagging the drawable with the same space keeps iOS from
        // applying an implicit conversion.
        // Display P3, as the engine renders the preview (`ParamDefaults`); extended for HDR's values past white.
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.extendedDisplayP3)
        (view.layer as? CAMetalLayer)?.wantsExtendedDynamicRangeContent = true
        return view
    }

    /// `MTKView` has no intrinsic size, and a representable with no size
    /// proposal collapses to a zero-by-zero drawable even inside a ZStack
    /// that fills the screen. That made the canvas render at its old size and
    /// the composition look like a small card. Accept the proposed size, or
    /// the parent's dimensions when the proposal has no concrete value.
    func sizeThatFits(_ proposal: ProposedViewSize,
                      uiView: MTKView,
                      context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else {
            return nil
        }
        return CGSize(width: width, height: height)
    }

    func updateUIView(_ view: MTKView, context: Context) {
        renderer?.setTexture(texture)
        renderer?.setViewport(zoom: zoom,
                              pan: CGPoint(x: pan.width, y: pan.height),
                              size: view.bounds.size)
#if DEBUG
        if ProcessInfo.processInfo.environment["SPEKTRAFILM_CANVAS_LOG"] == "1" {
            NSLog("SpektraLab canvas bounds=%@ drawable=%@ texture=%dx%d",
                  NSCoder.string(for: view.bounds),
                  NSCoder.string(for: view.drawableSize),
                  texture?.width ?? 0,
                  texture?.height ?? 0)
        }
#endif
        view.setNeedsDisplay()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(renderer: renderer)
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        weak var renderer: CanvasRenderer?

        init(renderer: CanvasRenderer?) {
            self.renderer = renderer
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            renderer?.draw(in: view)
        }
    }
}
