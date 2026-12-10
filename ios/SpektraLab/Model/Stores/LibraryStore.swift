//  LibraryStore.swift — The 底片 wall: the photos and their index, saved recipes and favourite films, the clipboard, import and batch state.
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
final class LibraryStore {
    /// Every imported photograph, newest first. The originals and thumbnails
    /// live on disk; this array is the UI's index into them.
    var library: [LibraryPhoto] = []

    /// Named looks (Model/RecipeLibrary.swift) and the films starred in pickers.
    var savedRecipes: [SavedRecipe] = []

    /// 最近删除: photos taken off the wall, their files kept 30 days (`ViewModel+Trash.swift`), newest first.
    var trash: [TrashedPhoto] = []

    var favoriteFilms: [String] = []

    /// A modal, wall-level operation: importing, opening, or applying a recipe
    /// across a selection. It is separate from `state`, which belongs to the
    /// editor's engine session.
    var libraryBusy: String?

    var libraryMessage: String?

    /// Files picked again that were all imported before: the wall asks whether to import them anyway.
    var reimportOffer: ViewModel.ReimportOffer?

    /// The last copied look. Kept in UserDefaults as well as memory, so
    /// closing the app does not lose a recipe the person just copied.
    var clipboardRecipe: PhotoRecipe?

    /// The parts of the copied look a paste writes (选择性复制, remembered: `RecipeGroup`).
    var clipboardGroups: Set<RecipeGroup> = RecipeGroup.remembered()

    /// The photograph the clipboard recipe came from. It is deliberately not a
    /// valid paste target: a recipe is copied *from* this frame, not back onto
    /// it, and the wall dims it while the recipe is on the clipboard.
    var recipeSourcePhotoID: UUID?

    /// Files that did not come in, one line each (name: why), shown in an alert after the import.
    var importFailures: ViewModel.ImportFailures?

    /// The wall's reminder: waiting shots and their size, nil when there are none or it is snoozed.
    /// Bumped by a snooze: the reminder reads UserDefaults, which Observation does not see.
    var cullSnoozes = 0

    var batchExporting = false

    /// Imports whose thumbnail ImageIO could not make (LibRaw's formats): developed one at a time once the
    /// import loop is done. Run alongside the loop, RAW decodes overlapped (ImageIO then refused other RAWs'
    /// thumbnails) and each put back the status it found, leaving "正在导入 11/24" on screen.
    var thumbnailsToDevelop: [UUID] = []
}
