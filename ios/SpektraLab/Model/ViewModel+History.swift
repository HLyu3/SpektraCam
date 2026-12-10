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


    /// The uncropped photograph for the crop screen.
    func cropSourceImage() -> UIImage? {
        originalData.flatMap { LibraryThumbnail.from(data: $0, maxPixel: 1600)?.0 }
    }

    /// Saved on the photo at once (not with the recipe), then the preview is re-exposed.
    func setCrop(_ new: FrameCrop) {
        guard new != crop, !exporting else { return }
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
        // The button lights up even if the original cannot be decoded, so a
        // failure is not mistaken for a dead button (and is not retried per touch move).
        showingOriginal = on
        if on {
            originalTexture = originalTexture ?? makeOriginalTexture()
            guard let originalTexture else { statusText = String(localized: "无法读取原图"); return }
            renderer?.setHDR(nil)          // the original as the camera wrote it, SDR
            renderer?.setTexture(originalTexture)
            renderedTexture = originalTexture
        } else {
            show(printTexture)
            renderer?.setHDR(hdrAnswer?.curve?.tables)
        }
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
                let frame = try? await Task.detached(priority: .userInitiated) {
                    PreviewFrame(texture: try layer2.texture(source, look, locals: locals), source: source,
                                 width: source.width, height: source.height, elapsedMs: 0, progressID: "")
                }.value
                // A newer engine render replaced the source meanwhile: its texture wins.
                if let frame, self.layer2Source === source {
                    self.show(frame.texture)
                }
            }
            self?.layer2Running = false
        }
    }
}
