//  SpektraLabApp.swift — the app: one window, one `ViewModel` (which owns the one engine), and the root view that
//  shows the editor while a photo is open and the 底片 / camera / light table pages otherwise.

import Security
import SwiftUI

@main
struct SpektraLabApp: App {
    @State private var model = ViewModel()
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    init() {
        CrashLog.install()          // first: a crash anywhere after this leaves a note for the next launch
        GPUWork.watch()
        Self.forgetCameraLink()
    }

    /// The connection to a Sony camera was taken out again (2026-12-30): its user name and password leave the Keychain, where
    /// even deleting the app would have left them, and its settings go with them. Once.
    private static func forgetCameraLink() {
        let settings = UserDefaults.standard, done = "SpektraLab.cameraLinkForgotten"
        guard !settings.bool(forKey: done) else { return }
        let status = SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: "SpektraLab.camera"] as CFDictionary)
        NSLog("SpektraLab camera login: %@", status == errSecSuccess ? "deleted" : status == errSecItemNotFound ? "none kept" : "not deleted (\(status))")
        guard status == errSecSuccess || status == errSecItemNotFound else { return }      // tried again at the next launch
        for key in ["ImportTo", "Saved", "Shortcut", "Columns", "ImportRaw", "ImportRawAlbum"] { settings.removeObject(forKey: "SpektraLab.camera" + key) }
        settings.set(true, forKey: done)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .modifier(LabWindowWidth())
                .preferredColorScheme(.dark)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)   // the two largest sizes break every bar
        }
    }
}

/// The root view.
struct ContentView: View {
    @Environment(ViewModel.self) var model
    @Environment(\.scenePhase) private var phase

    private var editing: Bool {
        model.editingPhotoID != nil && !model.batchExporting
    }

    /// The editor has come in and hides the pages.
    @State private var covered = false

    var body: some View {
        ZStack {
            // They stay under the editor: built again as it closed (the wall, then the camera and the light table), they took the
            // frames of its way out.
            MainTabs(editing: editing)
                .opacity(covered && editing ? 0 : 1)
                .allowsHitTesting(!editing)
                .unheard(editing)
            ZStack {
                if editing { EditorView().transition(.opacity) }
            }
            .animation(.labChoice, value: editing)
        }
        .task(id: editing) {
            covered = false
            if editing, (try? await Task.sleep(for: .seconds(0.5))) != nil { covered = true }
        }
        // A long export or import, a film in its bath: the screen does not lock over it.
        .onChange(of: model.exporting || model.batchExporting || model.libraryBusy != nil || model.capture.inDarkroom || model.capture.atLab != nil || !model.capture.clipQueue.isEmpty) { _, busy in
            UIApplication.shared.isIdleTimerDisabled = busy
        }
        // A file sent from another app ("Open in Spektra Cam"): imported, then its Inbox copy removed.
        .onOpenURL { url in
            Task {
                // Sent on purpose, and its Inbox copy goes right after: no "imported before" offer that would read it later.
                await model.importFiles(from: [url], again: true)
                if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
            }
        }
        .onChange(of: phase, initial: true) { _, now in
            switch now {
            case .active:
                model.sceneBecameActive()
                AutoBackup.shared.run()
                UpdateCheck.shared.check()
            case .background:
                model.sceneWentToBackground()          // first: the backup copies what it saved
                AutoBackup.shared.run(background: true)
            default: break
            }
        }
#if DEBUG
        .task { await runTestHooks() }
#endif
    }
}

/// A phone's screen stays upright (its pages are laid out for that); a screen wide both ways — the iPhone Duo open,
/// an iPad — turns, and the pages follow the window (`LabLayout`).
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.turns(window?.windowScene) ? .all : .portrait
    }

    /// The interface turns with the device on this scene's screen.
    static func turns(_ scene: UIWindowScene?) -> Bool {
        guard let screen = scene?.screen.bounds.size else { return false }
        return min(screen.width, screen.height) >= LabLayout.wideWidth
    }
}
