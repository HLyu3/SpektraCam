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
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Color.labCream)
            Text(model.editor.noFilm ? String(localized: "原图，不经过胶片") : model.currentPaperName)
                .font(.system(.caption2, weight: .medium))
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
                .font(.system(.caption2, design: .rounded, weight: .semibold))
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
            .font(.system(.caption2, design: .rounded, weight: .medium))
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
            .labGlass(in: Capsule())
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
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Color.labCream.opacity(enabled ? 1 : 0.3))
                .frame(width: 38, height: 40)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

