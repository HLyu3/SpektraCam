//  HandOver.swift — pictures that reached the app while it was not running: shared from Photos / other apps (the
//  share extension's Inbox in the app group) and shot from the Lock Screen (the capture extension's session folders).
//  Taken in each time the app comes forward.

import Foundation
import LockedCameraCapture

extension ViewModel {
    /// "group." + this app's bundle id; the share extension (id + ".share") works out the same name.
    static var appGroupID: String { "group." + (Bundle.main.bundleIdentifier ?? "") }

    func collectHandedOver() async {
        guard !handingOver else { return }
        handingOver = true
        defer { handingOver = false }
        guard !exporting, !batchExporting else { return }
        let fm = FileManager.default
        if let root = fm.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID) {
            let inbox = root.appendingPathComponent("Inbox", isDirectory: true)
            let files = ((try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)) ?? [])
                .filter { !$0.lastPathComponent.hasPrefix(".") }
            if !files.isEmpty {
                // Each shared file sits in a folder of its own (older builds put it straight in the Inbox): the files
                // themselves are imported, so an odd extension is tried as before rather than skipped by a folder walk.
                let shared = files.flatMap { f in
                    (try? f.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                        ? ((try? fm.contentsOfDirectory(at: f, includingPropertiesForKeys: nil)) ?? []).filter { !$0.lastPathComponent.hasPrefix(".") }
                        : [f]
                }
                NSLog("SpektraLab handover: %d shared file(s)", shared.count)
                if !shared.isEmpty { await importFiles(from: shared, again: true) }
                for f in files { try? fm.removeItem(at: f) }
            }
        }
        guard #available(iOS 18.0, *) else { return }
        // Lock Screen shots (from the set-aside Lock Screen camera; none are written now): developed with the roll
        // loaded in the camera, like a shot taken in the app.
        let roll = UserDefaults.standard.string(forKey: "SpektraLab.cameraRoll") ?? StockCatalog.defaultFilm
        let develop = true       // every shot is developed in the app, in the background (nothing goes to Photos)
        for folder in LockedCameraCaptureManager.shared.sessionContentURLs {
            let shots = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { ["heic", "jpg", "jpeg", "dng"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            NSLog("SpektraLab handover: %d Lock Screen shot(s)", shots.count)
            var kept = 0
            for url in shots {
                guard let data = try? Data(contentsOf: url) else { continue }
                let isRAW = url.pathExtension.lowercased() == "dng"
                let thumb = roll.isEmpty
                    ? await addShotToPhotos(data, isRAW: isRAW)
                    : await addCapturedShot(data, isRAW: isRAW, look: rollRecipe(roll) ?? .standard, develop: develop)
                if thumb != nil { kept += 1; try? fm.removeItem(at: url) }
            }
            // The folder goes only once every shot is kept: one that failed is tried again next time.
            if kept == shots.count { try? await LockedCameraCaptureManager.shared.invalidateSessionContent(at: folder) }
        }
    }

    /// The Camera Control button / control ran `SpektraCaptureIntent` with the phone unlocked: show the camera.
    func takeCameraRequestFromIntent() {
        let at = UserDefaults.standard.double(forKey: SpektraCaptureIntent.openCameraKey)
        guard at > 0, Date().timeIntervalSince1970 - at < 15 else { return }
        UserDefaults.standard.removeObject(forKey: SpektraCaptureIntent.openCameraKey)
        if editingPhotoID != nil { closeEditor() }
        cameraRequested = true
    }
}
