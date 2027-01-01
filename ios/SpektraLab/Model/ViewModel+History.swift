//  ViewModel+History.swift — undo / redo and crop / straighten. Split out of ViewModel+Editor.swift (2026-12-03).

import Foundation
import SwiftUI
import Metal
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import ImageIO
import CoreImage
import Observation

extension ViewModel {
    // MARK: - undo


    var editSnapshot: EditSnapshot { EditSnapshot(recipe: currentRecipe, crop: crop) }

    func resetHistory() {
        undoStack = []
        redoStack = []
        settled = editSnapshot
        recordHistoryStep(editSnapshot)       // how it opened: 编辑历史's first step (once)
    }

    /// Every change to the look or the crop restarts the settle timer (Observation fires once per change, so it
    /// re-arms itself).
    func watchHistory() {
        withObservationTracking { _ = recipe; _ = crop } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.scheduleSettle(); self?.watchHistory() }
        }
    }

    func scheduleSettle() {
        guard settled != nil else { return }
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    /// The edits since the last step become one step.
    func settle() {
        guard let before = settled else { return }
        let now = editSnapshot
        guard now != before else { return }
        undoStack.append(before)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack = []
        settled = now
        recordHistoryStep(now)
    }

    func undo() {
        guard !exporting else { return }
        settleTask?.cancel()
        settle()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(editSnapshot)
        restore(previous)
        followHistory(to: previous)
    }

    func redo() {
        guard !exporting else { return }
        settleTask?.cancel()
        settle()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(editSnapshot)
        restore(next)
        followHistory(to: next)
    }

    func restore(_ target: EditSnapshot) {
        setShowingOriginal(false)
        let now = editSnapshot
        settled = target
        // Only 后期 differs: re-run the GPU pass, no re-exposure.
        var sameLook = now.recipe
        sameLook.adjustments = target.recipe.adjustments
        if sameLook == target.recipe && now.crop == target.crop {
            setAdjustments(target.recipe.adjustments ?? Adjustments())
            return
        }
        apply(target.recipe)
        if target.crop != crop {
            crop = target.crop
            originalTexture = nil
            if let id = editingPhotoID, let index = library.firstIndex(where: { $0.id == id }) {
                library[index].crop = target.crop.isIdentity ? nil : target.crop
                saveLibraryManifest()
            }
        }
        reloadPreviewForFilmEffect()
    }

    // MARK: - crop and straighten


    /// Saved on the photo at once (not with the recipe), then the preview is re-exposed.
    func setCrop(_ new: FrameCrop) {
        guard new != crop, !exporting else { return }
        setShowingOriginal(false)
        crop = new
        originalTexture = nil
        if let id = editingPhotoID, let index = library.firstIndex(where: { $0.id == id }) {
            library[index].crop = new.isIdentity ? nil : new
            library[index].isEdited = true
            saveLibraryManifest()
        }
        reloadPreviewForFilmEffect()
    }

    func setShowingOriginal(_ on: Bool) {
        guard on != showingOriginal, !(on && exporting) else { return }
        NSLog("SpektraLab original: %@", on ? "show" : "hide")
        // The button lights up at once; the picture follows as soon as the original is decoded.
        showingOriginal = on
        if !on {
            show(printTexture)
        } else if let originalTexture {
            showOriginal(originalTexture)
        } else {
            makeOriginal()
        }
    }

    /// The original's picture, shown as soon as it is there if it is asked for.
    func makeOriginal() {
        guard !editor.makingOriginal, originalTexture == nil else { return }
        editor.makingOriginal = true
        Task { @MainActor in
            defer { editor.makingOriginal = false }
            while originalTexture == nil {
                guard let data = originalData, let device = renderer?.device else { return }
                let of = sourceGeneration, crop = crop, hint = originalTypeHint
                let made = await Self.originalTexture(data, hint: hint, crop: crop, device: device)
                guard of == sourceGeneration, crop == self.crop else { continue }       // another photo or cut meanwhile
                guard let made else {
                    if showingOriginal {
                        setShowingOriginal(false)
                        libraryMessage = String(localized: "无法读取原图")
                    }
                    return
                }
                originalTexture = made
            }
            if showingOriginal, let originalTexture { showOriginal(originalTexture) }
        }
    }

    private func showOriginal(_ texture: MTLTexture) {
        renderer?.setTexture(texture, original: true)
        renderedTexture = texture
    }

    /// Re-run only the Layer 2 pass over the cached preview; without one
    /// (Layer 2 was off) the engine renders once to make it.
    func runLayer2() {
        guard layer2Source != nil, let layer2 = Layer2Renderer.shared else {
            if recipe.finishActive { scheduleRender() }
            return
        }
        layer2Pending = true
        guard !layer2Running else { return }
        layer2Running = true
        Task { @MainActor [weak self] in
            while let self, self.layer2Pending, let source = self.layer2Source {
                self.layer2Pending = false
                let look = self.previewAdjustments
                let locals = self.recipe.finishLocals
                let zoomed = self.editor.detail.flatMap { $0.develop == self.editor.develops ? $0 : nil }
                let frame = try? await Task.detached(priority: .userInitiated) {
                    PreviewFrame(texture: try layer2.texture(source, look, locals: locals), source: source,
                                 width: source.width, height: source.height, elapsedMs: 0, progressID: "",
                                 detail: try zoomed?.finished(look, locals, whole: source))
                }.value
                // A newer engine render replaced the source meanwhile: its texture wins.
                if let frame, self.layer2Source === source {
                    if let zoomed, let texture = frame.texture, case .texture(let detail)? = frame.detail {
                        self.show(texture, detail: .init(texture: detail, rect: zoomed.part.rect, of: ObjectIdentifier(texture)))
                    } else {
                        self.show(frame.texture)
                    }
                }
            }
            self?.layer2Running = false
        }
    }
}
