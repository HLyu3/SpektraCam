//  SpektraLabApp.swift — the app: one window, one `ViewModel` (which owns the one engine), and the root view that
//  shows the editor while a photo is open and the 底片 / camera / light table pages otherwise.

import SwiftUI

@main
struct SpektraLabApp: App {
    @State private var model = ViewModel()
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    init() {
        CrashLog.install()          // first: a crash anywhere after this leaves a note for the next launch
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
        (model.editingPhotoID != nil || model.openingPreview != nil) && !model.batchExporting
    }

    var body: some View {
        ZStack {
            if editing {
                EditorView().transition(.opacity.combined(with: .scale(scale: 1.015)))
            } else {
                MainTabs().transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: model.editingPhotoID)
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
