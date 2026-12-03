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
}
