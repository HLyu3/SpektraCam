//  EditorSessionStore.swift — The open photo: its look, crop, undo history, renders and 后期 state, the editor's tools.
//  State only; `ViewModel` (the coordinator: one engine session, shared by every page) drives it and forwards
//  each property, so `model.<name>` still works. Observation tracks each property on its own.

import Foundation
import Metal
import Observation
import PhotosUI
import SwiftUI
import UIKit

@MainActor
@Observable
final class EditorSessionStore {
    var renderedTexture: MTLTexture? {
        didSet {
            let size = renderedTexture.map { CGSize(width: $0.width, height: $0.height) }
            if size != pictureSize { pictureSize = size }
        }
    }

    // Narrow mirrors, assigned only when they change: a view that reads one of these instead of `recipe` or
    // `renderedTexture` is not redrawn on every slider tick or every render.
    /// The shown picture's pixel size; nil while there is none.
    private(set) var pictureSize: CGSize?
    /// `recipe.noFilm == true`.
    private(set) var noFilm = false
    /// The recipe has 局部 layers.
    private(set) var hasLocals = false
    /// The recipe's 水印.
    private(set) var watermarks: [WatermarkPlacement]?

    /// What identifies the current render.
    ///
    /// The engine gives every render a progress id, and it is a new string
    /// each time -- so it is what tells SwiftUI that the picture changed.
    /// The texture itself cannot: `MTLTexture` is not `Hashable`, and its
    /// `hashValue` does not exist.
    var renderIdentity: String = ""

    var lastRenderMs: Double = 0

    var sourceSize: CGSize = .zero

    /// The look on the canvas. Every control reads it and writes it through `edit`, which decides
    /// what the change costs: a reopen (stocks), a reload (the film gate), the 后期 pass alone, or a
    /// parameter update. Adding a control is a field on `PhotoRecipe`, its wire in `engineDelta`,
    /// and a binding through `edit` — nothing here.
    var recipe = PhotoRecipe.standard {
        didSet {
            if (recipe.noFilm == true) != noFilm { noFilm = recipe.noFilm == true }
            let locals = recipe.localAdjustments?.isEmpty == false
            if locals != hasLocals { hasLocals = locals }
            if recipe.watermarks != watermarks { watermarks = recipe.watermarks }
        }
    }

    /// Crop and straighten of the photograph being edited.
    var crop = FrameCrop()

    /// Undo / redo over everything the editor changes (the look and the crop).
    /// A burst of changes (a slider drag) settles into one step after a pause.
    var canUndo = false

    var canRedo = false

    var undoStack: [ViewModel.EditSnapshot] = [] { didSet { canUndo = !undoStack.isEmpty } }

    var redoStack: [ViewModel.EditSnapshot] = [] { didSet { canRedo = !redoStack.isEmpty } }
    /// Bumped when a step is kept in 编辑历史, so its sheet reads the file again.
    var historyVersion = 0

    /// The state the last step ended in; nil outside the editor.
    var settled: ViewModel.EditSnapshot?

    var settleTask: Task<Void, Never>?

    /// Hold-to-compare: the imported photograph itself, before film and 后期.
    var showingOriginal = false

    var originalTexture: MTLTexture?

    /// What the canvas goes back to when the compare button is released.
    var printTexture: MTLTexture?

    /// The last engine preview, kept while Layer 2 is active so a slider only
    /// re-runs the pass.
    var layer2Source: Layer2Source?

    var layer2Pending = false

    var layer2Running = false

    /// The date back's date and data line: the photograph's, not the look's.
    var dateStampDate = Date()

    var shootingDataText = "1/125  F2.8  ISO 400  50mm"

    /// Non-nil while the wall is showing and a photograph should be open in
    /// the editor. `ContentView` switches the whole screen on this.
    var editingPhotoID: UUID?

    /// The 局部 layer the panel and the handles work on.
    var selectedLocal: UUID?
    /// Which part of that layer's mask (0 = its own shape) the handles, the brush and the part's controls work on.
    var selectedLocalPart = 0

    /// 局部 › 显示范围: bumped to tint the layer's mask red over the picture for a moment.
    var localMaskFlash = 0

    /// The recipe the editor opened with. `closeEditor` compares against it so
    /// merely viewing a photo does not mark it as edited.
    var editingBaseRecipe: PhotoRecipe?

    var editingBaseCrop = FrameCrop()

    /// Open a wall photo in the editor. The wall stays on screen with a small
    /// progress label until the engine has the first preview, so the editor
    /// never appears as an empty "add a photo" screen.
    /// A photo opening in the editor, with its kept develop shown at once while the engine loads it (the owner:
    /// the editor should open at once once a photo is developed). nil when none is opening or none is kept.
    var openingPreview: UIImage?
    /// Thumbnail / large develops in flight on the engine's one session (`renderThumbnail`). Opening a photo waits
    /// for them: one landing between the editor's open and its render left the editor showing that other photo.
    @ObservationIgnored var thumbnailRenders = 0

    /// The eyedropper is out: the next tap on the picture is a grey to balance on.
    var pickingNeutral = false
    /// 修复 is placing spots: each tap on the picture heals a speck there.
    var pickingRepair = false
    var repairNote: String?

    /// What the last pick did, or why it could not.
    var neutralNote: String?

    /// The photo developed through each film on its own paper, small, as they arrive; keyed by film id.
    var filmGrid: [String: UIImage] = [:]

    var filmGridRunning = false

    var filmGridTask: Task<Void, Never>?

    /// The look the grid was made for (photo + recipe + crop): reopened unchanged, the cards are shown at once.
    var filmGridKey: String?

    /// What the engine said of this session's HDR curve while the photo's HDR is on: the curve, or why none.
    var hdrAnswer: HDRSessionCurve.Answer?

    /// The picture on the canvas, red / green / blue, 64 bins each; nil while hidden.
    var histogram: [[Float]]?

    var histogramBusy = false

    var histogramAgain = false
}
