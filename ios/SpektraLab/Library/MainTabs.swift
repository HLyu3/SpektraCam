//  MainTabs.swift — the app's three places: 底片 (the library, home), 拍摄 (the camera, rising from the bottom),
//  观片台 (pushed in from the right), and 一卷 (the film camera, over the camera page). No tab bar since 2026-11-17. 配方与胶片 lives in Settings (rarely visited; the camera's roll grid has the recipes too). Replaces the buttons that were spread over the library's header (2026-11-16).

import LockedCameraCapture
import SwiftUI

struct MainTabs: View {
    @Environment(ViewModel.self) private var model
    /// The editor is open over the pages.
    let editing: Bool
    enum Place: Hashable { case library, camera, table, roll, shelf, darkroom; var over: Bool { self == .roll || self == .shelf || self == .darkroom } }
    /// 底片 is home. The camera rises over it from the bottom (the floating shutter button) and sinks back; the
    /// light table is pushed in from the right (the header's button) and goes back the same way. 2026-11-17: a tab
    /// bar with the pages in a row slid 底片 → 观片台 across a black camera page — the owner wanted no tab bar.
    @State private var place: Place = .library
    /// The page that is live (camera running, table open). It changes a beat BEFORE `place` moves, so starting a page
    /// is not done in the frames of its slide.
    @State private var live: Place = .library
    /// The camera and the light table are built once, a moment after launch, and then only moved: building them as
    /// they slid in made the slide stutter. Off screen they are idle (`active` false: camera stopped, viewfinder
    /// paused; the table's background develops stopped, the table itself closed after 30 s).
    @State private var mounted: Set<Place> = [.library]
    @AppStorage(CameraMode.key) private var mode = ""
    @State private var choosing = false
    /// The roll that is on the darkroom's bench.
    @State private var darkroom: UUID?
    /// Where the shelf and the darkroom go back to: the wall or the film camera, and the wall or the shelf.
    @State private var shelfFrom: Place = .library
    @State private var darkroomFrom: Place = .library
    /// The roll that is put on the shelf as it opens.
    @State private var putDown: UUID?
    /// The film camera and the darkroom fade in and out over the page they are opened from, and over the one they leave for.
    @State private var beneath: Place = .library
    /// From one of them to another: the old one is gone before the new one comes, with black between them, so that two 3D scenes are never
    /// drawn at once.
    @State private var changing = false
    /// Reduce Motion: pages cross-fade in place instead of sliding.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func go(_ next: Place) {
        guard next != place, !changing else { return }
        if next.over, place.over {
            withAnimation(.easeIn(duration: 0.2)) { changing = true }
            Task {
                try? await Task.sleep(for: .seconds(0.35))
                live = next; place = next
                withAnimation(.easeOut(duration: 0.3)) { changing = false }
            }
            return
        }
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) {
            if next.over { beneath = place } else if place.over { beneath = next }
            mounted.insert(next); live = next
        }
        DispatchQueue.main.async {
            // The film camera's pages fade, and quickly: their scene is built behind the black.
            withAnimation(reduceMotion || place.over || next.over ? .labChoice : .labPage) { place = next }
        }
    }

    private func openCamera() { choosing = false; go(.camera) }
    /// The camera picked for good, or the question which one.
    private func shoot(_ wanted: CameraMode) {
        guard place == .library || place == .table else { return }
        switch !Older.hasFilmCamera ? .phone : wanted == .ask ? CameraMode(rawValue: mode) ?? .ask : wanted {
        case .phone: go(.camera)
        case .film: go(.roll)
        case .ask: withAnimation(.labChoice) { choosing = true }
        }
    }
    private func closeCamera() { go(.library) }

    /// Nothing at all on iOS 17, though the header does not say so: read there, it stops the app.
    private static let fromLockScreen: String = { if #available(iOS 18.0, *) { NSUserActivityTypeLockedCameraCapture } else { "none" } }()

    /// 胶片相机, 胶卷架 and 暗房 (`Older.hasFilmCamera`).
    @available(iOS 18.0, *)
    @ViewBuilder private var filmPages: some View {
        if place == .roll, !changing {
            RollView(model: model, active: live == .roll, cameraNext: live == .camera, close: { go(.library) }, toCamera: { go(.camera) })
                .transition(.opacity)
                .zIndex(3)
        }
        if place == .shelf, !changing {
            ShelfView(model: model, new: putDown, was: darkroom, close: { go(shelfFrom) }, toCamera: { go(.roll) })
                .transition(.opacity)
                .zIndex(3)
        }
        if place == .darkroom, !changing, let id = darkroom {
            DarkroomView(model: model, id: id, active: live == .darkroom, close: { go(.library) }, back: { putDown = nil; go(darkroomFrom) })
                .transition(.opacity)
                .zIndex(3)
        }
    }

    var body: some View {
        GeometryReader { geo in
            // Pages wait off screen by the WHOLE screen, insets included: a side inset (the iPhone Duo's outer
            // screen keeps its status bar down the right edge) otherwise left the waiting light table showing there.
            let w = geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing
            let h = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            ZStack {
                Color.black.ignoresSafeArea()
                PhotoLibraryView()
                    // Under a pushed page, as in a navigation stack: a third of the way left, dimmed.
                    .offset(x: place == .table && !reduceMotion ? -w * 0.3 : 0)
                    .overlay { Color.black.opacity(place == .table ? 0.35 : 0).ignoresSafeArea().allowsHitTesting(false) }
                    .allowsHitTesting(place == .library)
                    .unheard(place != .library || choosing)
                if mounted.contains(.table) {
                    LightTablePane(model: model, close: { go(.library) }, active: live == .table)
                        .frame(minWidth: 0, maxWidth: .infinity)      // as below
                        .background(LabBackdrop().ignoresSafeArea())
                        .offset(x: place == .table || reduceMotion ? 0 : w)
                        .opacity(place == .table || !reduceMotion ? 1 : 0)
                        .allowsHitTesting(place == .table)
                        .unheard(place != .table)
                        .zIndex(1)
                }
                if mounted.contains(.camera) {
                    let up = (place.over ? beneath : place) == .camera
                    ZStack {
                        Color.black.ignoresSafeArea()
                        CameraView(model: model, close: closeCamera, active: live == .camera, openRoll: { go(.roll) }, rollOpen: place.over || live.over)
                    }
                    // The window's width whatever its rows need: a page 400 pt wide at least widened the stack on a
                    // narrower phone, and the wall under it was laid out past the right edge.
                    .frame(minWidth: 0, maxWidth: .infinity)
                    // The folded Duo: the camera's settings column stands in the status bar strip, so the page reaches
                    // into it (a moving page takes taps only inside its own frame; the column alone reaching out did not).
                    .ignoresSafeArea(edges: LabLayout.cameraInStrip(width: geo.size.width, trailing: geo.safeAreaInsets.trailing) ? .trailing : [])
                    .offset(y: up || reduceMotion ? 0 : h)
                    .opacity(up || !reduceMotion ? 1 : 0)
                    .allowsHitTesting(place == .camera)
                    .unheard(place != .camera)
                    .zIndex(2)
                }
                if place.over { Color.black.ignoresSafeArea().transition(.opacity).zIndex(2.5) }
                // Built anew each visit and gone with it: a whole 3D scene, kept only while it is looked at.
                if #available(iOS 18.0, *) { filmPages }
                if choosing {
                    CameraChoice(pick: { picked, keep in
                        if keep { mode = picked.rawValue }
                        go(picked == .film ? .roll : .camera)
                        withAnimation(.labChoice) { choosing = false }
                    }, cancel: { withAnimation(.labChoice) { choosing = false } })
                        .transition(.opacity)
                        .zIndex(4)
                }
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            mounted.formUnion([.camera, .table])
        }
        // The editor goes back to the wall, whichever page it was opened from: that one stops at once and is gone once it is covered.
        .task(id: editing) {
            guard editing, place != .library else { return }
            live = .library
            try? await Task.sleep(for: .seconds(0.5))       // at once when the editor has closed already
            place = .library
        }
        .onChange(of: model.lightTableRequested) { _, wanted in
            if wanted { model.lightTableRequested = false; go(.table) }
        }
        .onChange(of: model.capture.darkroomRequested) { _, wanted in
            guard let wanted else { return }
            model.capture.darkroomRequested = nil; darkroom = wanted
            if place == .roll { shelfFrom = .roll }
            darkroomFrom = place.over ? .shelf : .library
            go(.darkroom)
        }
        .onChange(of: model.capture.shelfRequested) { _, wanted in
            guard wanted else { return }
            model.capture.shelfRequested = false
            putDown = model.capture.putDown; model.capture.putDown = nil
            shelfFrom = place == .roll ? .roll : .library
            go(.shelf)
        }
        .onAppear {
            if model.cameraRequested { model.cameraRequested = false; openCamera() }
            if let wanted = model.shootRequested { model.shootRequested = nil; shoot(wanted) }
        }
        .onChange(of: model.shootRequested) { _, wanted in
            if let wanted { model.shootRequested = nil; shoot(wanted) }
        }
#if DEBUG
        .onTour { what in if let to = ["go:camera": Place.camera, "go:library": .library, "go:table": .table, "go:roll": .roll][what] { go(to) } }
        .onAppear { if ProcessInfo.processInfo.environment["SPEKTRAFILM_UI_TEST_ROLL"] != nil { go(.roll) } else if ProcessInfo.processInfo.environment["SPEKTRAFILM_UI_TEST_SHELF"] != nil { go(.shelf) } }
        .onChange(of: model.capture.rolls.first?.id) { _, id in if #available(iOS 18.0, *), DarkroomStage.own != nil, place == .library { model.capture.darkroomRequested = id } }
#endif
        // The camera configured in the background at launch, so the first 拍摄 only has to start it.
        .task {
            let d = UserDefaults.standard
            let format = CameraController.Format(rawValue: d.string(forKey: "SpektraLab.cameraFormat") ?? "") ?? .proRAW
            let mp = d.object(forKey: "SpektraLab.cameraSizeMP") as? Int ?? 12
            CameraController.shared.prepare(format: format, mp: mp)
        }
        // Camera Control pressed while locked: the capture extension asked to unlock and handed over — the camera.
        .onContinueUserActivity(Self.fromLockScreen) { _ in
            if model.editingPhotoID != nil { model.closeEditor() }
            openCamera()
        }
        // The Camera Control button while the app is already open.
        .onReceive(NotificationCenter.default.publisher(for: SpektraCaptureIntent.openCamera)) { _ in
            model.takeCameraRequestFromIntent()
        }
        .onChange(of: model.cameraRequested) { _, wanted in
            if wanted { model.cameraRequested = false; openCamera() }
        }
    }
}

extension View {
    /// A page VoiceOver passes over. In a container of its own: the plain modifier, false for the page that is up,
    /// takes back every `accessibilityHidden(true)` inside it.
    func unheard(_ on: Bool) -> some View { accessibilityElement(children: .contain).accessibilityHidden(on) }
}
