//  CaptureSessionStore.swift — Camera shots on their way in: the develop queue and the viewfinder's film looks. The camera hardware itself is `CameraController`.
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
final class CaptureSessionStore {
    /// Shots waiting to be developed and exported, and whether one is under way.
    var developPending = 0

    var developQueue: [UUID] = []

    var developRunning = false

    /// The shots queued or being developed, for the wall's tiles (a progress mark on each).
    var developingIDs: Set<UUID> = []

    var viewfinderLUTs: [String: Data] = [:]

    /// Set when the app should show the camera; the wall presents it and clears this.
    var cameraRequested = false
    /// The same for one of the two cameras: `.ask` is the wall's shutter button, whichever is set or picked.
    var shootRequested: CameraMode?
    /// The film camera's roll while there are pictures on it: the wall says where they are.
    var roll: (film: String, taken: Int, length: Int, over: Bool)?
    /// The rolls that are out of it, waiting to be developed or printed; the one 冲印店 is at work on.
    var rolls: [FilmRoll] = []
    var atLab: UUID?
    /// Those on the shelf.
    var waiting: [FilmRoll] { rolls.filter { $0.id != atLab } }
    /// Set when the shelf should be opened, and the roll that is put on it then.
    var shelfRequested = false
    var putDown: UUID?
    /// Set when one of them should be opened in the darkroom.
    var darkroomRequested: UUID?
    var inDarkroom = false

    /// The videos shot on film: waiting to be developed, or developed not long ago (`ViewModel+Clips`).
    var clips: [FilmClip] = []
    /// Without the one being recorded.
    var recorded: [FilmClip] { clips.filter { $0.seconds > 0 } }
    /// Those to be developed now, the first of them under way, and how far it is.
    var clipQueue: [UUID] = []
    var clipProgress: ClipProgress?
    /// A picture out of each, developed.
    var clipStills: [UUID: UIImage] = [:]
    @ObservationIgnored var clipTask: Task<Void, Never>?
    /// Set when their page should be opened.
    var clipsRequested = false
}
