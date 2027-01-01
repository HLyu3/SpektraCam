//  EditorLeafViews.swift — small views that each read one thing (texture, state, names, undo), so a render or a
//  slider tick redraws them and not the editor page. Split out of ContentView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

/// The canvas: only it reads the rendered texture. One view for every render — made anew each time, it took the fingers off
/// whatever they were dragging over the picture.
struct CanvasLayer: View {
    var model: ViewModel
    let zoom: CGFloat
    let pan: CGSize
    var body: some View {
        MetalCanvas(renderer: model.renderer, texture: model.renderedTexture, develop: model.renderIdentity, zoom: zoom, pan: pan)
    }
}

/// Zoomed in, the part on screen is being developed from the full-size photo, and it takes more than a moment.
struct DetailNote: View {
    var model: ViewModel
    var body: some View {
        if model.editor.detailing {
            Label { Text(String(localized: "正在显影细节…")) } icon: { ProgressView().controlSize(.mini).tint(Color.labCream) }
                .font(.system(.caption2, weight: .medium)).foregroundStyle(Color.labCream.opacity(0.8))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.black.opacity(0.35), in: Capsule())
                .transition(.opacity)
        }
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
                .foregroundStyle(Color.labDim)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.editor.noFilm ? String(localized: "无胶片，原图")
                            : String(localized: "当前胶片 \(model.currentLookName)，相纸 \(model.currentPaperName)"))
    }
}

/// Reading / rendering / exporting, once it takes more than a moment: a preview's render does not, and a held slider makes
/// ten of them a second.
struct BusyBadge: View {
    var model: ViewModel
    var reading = false
    @State private var shown = false
    var body: some View {
        let busy = reading || model.state == .rendering || model.state == .importing || model.exporting
        ZStack(alignment: .top) {
            Color.clear
            if busy, shown {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(reading || model.state == .importing ? String(localized: "读取中") : String(localized: "渲染中"))
                        .font(.caption2.weight(.medium))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .labGlassNote(in: Capsule())
                .padding(.top, 12)
                .transition(.opacity)
            }
        }
        .task(id: busy) {
            shown = false
            guard busy, (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            shown = true
        }
    }
}

/// Undo / redo, off while an export runs.
struct UndoButtons: View {
    var model: ViewModel
    var body: some View {
        HStack(spacing: 0) {
            button("arrow.uturn.backward", String(localized: "撤销"), model.canUndo && !model.exporting) { model.undo() }
            button("arrow.uturn.forward", String(localized: "重做"), model.canRedo && !model.exporting) { model.redo() }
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

/// 原图: held, the imported photograph is there for as long (as by a hold on the picture); tapped, until the next tap or edit.
/// It answered a hold alone, and a 48 MP RAW takes a moment to read: a tap was over before anything showed.
struct OriginalButton: View {
    var model: ViewModel
    /// When the finger came down, and whether the original was up already.
    @State private var press: (at: Date, wasUp: Bool)?

    var body: some View {
        let on = model.showingOriginal, reading = on && model.originalTexture == nil
        HStack(spacing: 5) {
            if reading {
                ProgressView().controlSize(.mini).tint(.black)
            } else {
                Image(systemName: on ? "eye.fill" : "eye")
            }
            Text(String(localized: "原图"))
        }
        .font(.system(.caption2, weight: .semibold))
        .foregroundStyle(on ? Color.black : Color.labCream)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(on ? Color.labCream : Color.labInk.opacity(0.72), in: Capsule())
        .labGlassInteractive(!on, in: Capsule())
        .fixedSize()
        .padding(7).contentShape(Rectangle()).padding(-7)          // 44 pt for the finger
        .onLongPressGesture(minimumDuration: .infinity, maximumDistance: .infinity, perform: {}, onPressingChanged: pressed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "看原图"))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.setShowingOriginal(!model.showingOriginal) }
        // A RAW's takes a second to develop: ready before it is asked for.
        .task(id: model.editingPhotoID) {
            guard model.editingPhoto?.isRAW == true, (try? await Task.sleep(for: .seconds(0.6))) != nil else { return }
            model.makeOriginal()
        }
    }

    private func pressed(_ down: Bool) {
        if down {
            press = (.now, model.showingOriginal)
            model.setShowingOriginal(true)
        } else if let was = press {
            press = nil
            // Let go before it could be read, it stays as after a tap: it was never seen.
            let held = was.at.timeIntervalSinceNow < -0.35 && model.originalTexture != nil
            if was.wasUp || held { model.setShowingOriginal(false) }
        }
    }
}
