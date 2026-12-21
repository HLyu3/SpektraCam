//  DebugHooks.swift — launch-time hooks for testing on a device (Debug builds only). Each is an environment
//  variable given at launch: `DEVICECTL_CHILD_<NAME>=… xcrun devicectl device process launch …`.
//
//  Root (`ContentView`), only when some SPEKTRAFILM_UI_TEST* variable is set:
//    _PATH=<file>          import the file when the library is empty, then open the first photo
//    _IMPORT_ONLY=1        do not open the first photo
//    _PHOTO=i              open the library's i-th photo instead of the first
//    _LIBRAW_CHECK=n       Core Image vs LibRaw on n RAWs from the Photos RAW album (log)
//    _VF_SHOT=n            viewfinder vs n ProRAW shots (log)
//    _OPEN_EACH=n          open and close n photos (_OPEN_FROM=i, _WARM=1) and log the timings
//  Editor (`EditorView`), on the open photo — these CHANGE it; _HISTORY_TO=0 takes it back:
//    _EXPORT=<heif|jpeg|tiff16|png> export the open photo to a file, logging estimate vs real size
//    _LOCAL_CHECK=1        局部 masks (luminance, brush, joined parts) of the open photo as PNGs in tmp/, coverage logged
//    _LOCAL_DEMO=1         a brush layer on the open photo with the 局部 tool open for 20 s, then removed again
//    _EDGE_STRIPED=1       film-edge exports render striped (engine patch), to read their memory in the log
//    _GRID=1               the film grid over every film, each card's mean RGB in the log (changes nothing)
//    _FILM=<id>  _PAPER=<id>  _GATE=<id>  _BORDER=1  _DATE=1  _EXPOSURE=<ev>  _HISTORY_TO=<step>  _ZOOM=<x>  _IMMERSIVE=1

#if DEBUG
import Photos
import SwiftUI
import UniformTypeIdentifiers

private let testEnvironment = ProcessInfo.processInfo.environment

private func test(_ name: String) -> String? {
    testEnvironment["SPEKTRAFILM_UI_TEST_" + name].flatMap { $0.isEmpty ? nil : $0 }
}

/// Log-average luminance of a frame (LIBRAW_CHECK).
private func logAverage(_ f: DecodedFrame) -> Double {
    f.pixels.withUnsafeBufferPointer { p in
        var s = 0.0, c = 0
        for i in stride(from: 0, to: f.width * f.height, by: 5) {
            s += log(max(0.288 * Double(p[i * 3]) + 0.712 * Double(p[i * 3 + 1]), 1e-5)); c += 1
        }
        return s / Double(max(c, 1))
    }
}

private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

extension ContentView {
    func runTestHooks() async {
        guard testEnvironment.keys.contains(where: { $0.hasPrefix("SPEKTRAFILM_UI_TEST") }) else { return }
        if let path = test("PATH"), model.library.isEmpty {
            await model.importFile(from: URL(fileURLWithPath: path))
        }
        let index = test("PHOTO").flatMap(Int.init) ?? 0
        if test("IMPORT_ONLY") != "1", model.library.indices.contains(index) {
            await model.openLibraryPhoto(model.library[index].id)
        }
        if test("EDGE_STRIPED") == "1" { ViewModel.edgeStriped = true }
        let environment = testEnvironment
        // LibRaw vs Core Image on the library's RAW photos: frame and exposure (log-average luminance), in the log.
        if let n = environment["SPEKTRAFILM_UI_TEST_LIBRAW_CHECK"].flatMap(Int.init) {
            var checked = 0
            // The system library's RAW album (read only).
            var sources: [(name: String, load: () async -> (Data, UTType)?)] = []
            if let album = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumRAW, options: nil).firstObject {
                let assets = PHAsset.fetchAssets(in: album, options: nil)
                for i in 0..<min(assets.count, n) {
                    let asset = assets.object(at: i)
                    sources.append((asset.localIdentifier, {
                        guard let got = try? await PhotoAssets.originalData(asset),
                              let type = got.type.flatMap(UTType.init), type.conforms(to: .rawImage) else { return nil }
                        return (got.data, type)
                    }))
                }
            }
            for source in sources where checked < n {
                guard let (data, type) = await source.load() else { continue }
                let photo = (name: source.name, x: 0)
                checked += 1
                let result = await Task.detached { () -> String in
                    do {
                        let ci = try ImageDecoder.decode(data: data, maxLongEdge: 1024, typeHint: type)
                        let lr = try ImageDecoder.debugLibRaw(data: data, typeHint: type, maxLongEdge: 1024)
                        let ev = (logAverage(lr) - logAverage(ci)) / log(2)
                        let aspect = (Double(lr.width) / Double(lr.height)) / (Double(ci.width) / Double(ci.height))
                        return String(format: "CI %dx%d LibRaw %dx%d aspect ratio %.4f exposure %+.2f EV",
                                      ci.width, ci.height, lr.width, lr.height, aspect, ev)
                    } catch { return "failed: \(error.localizedDescription)" }
                }.value
                NSLog("SpektraLab LIBRAW_CHECK %@ (%@, %d MB): %@", photo.name, type.identifier, data.count >> 20, result)
            }
            NSLog("SpektraLab LIBRAW_CHECK done, %d RAW", checked)
        }
        // Viewfinder calibration from the camera itself: the video frame at the shutter against the ProRAW shot.
        if let n = environment["SPEKTRAFILM_UI_TEST_VF_SHOT"].flatMap(Int.init) {
            let camera = CameraController.shared
            let latest = DebugLatestFrame()
            try? await Task.sleep(for: .seconds(3))
            model.cameraRequested = true                  // the camera page runs the camera
            try? await Task.sleep(for: .seconds(4))
            camera.setFormat(.proRAW)
            camera.onFrame = PhotoLibraryView.debugFrameKeeper(latest)     // after the camera page set its own
            try? await Task.sleep(for: .seconds(1))
            var pairs: [(a: [Float], s: [Float])] = []
            for _ in 0..<n {
                // Taken back each time: the camera page sets its own when it (re)appears.
                camera.onFrame = PhotoLibraryView.debugFrameKeeper(latest)
                try? await Task.sleep(for: .seconds(0.5))
                let frame = latest.lock.withLock { latest.frame }
                guard let frame else { NSLog("SpektraLab VF_SHOT: no video frame (onFrame %@)", camera.onFrame == nil ? "nil" : "set"); continue }
                let shot: CameraController.Shot
                do { shot = try await camera.capture(.proRAW, flash: .off) } catch { NSLog("SpektraLab VF_SHOT capture: %@", "\(error)"); continue }
                NSLog("SpektraLab VF_SHOT frame %.0fx%.0f, shot %d KB", frame.extent.width, frame.extent.height, shot.data.count >> 10)
                let meters = await Task.detached { ImageDecoder.debugMeterCompare(frame: frame, data: shot.data, method: "protect_highlights") }.value
                NSLog("SpektraLab VF_SHOT meter: %@", meters)
                if let pair = await Task.detached(operation: {
                    ImageDecoder.debugApplePair(data: shot.data, typeHint: .rawImage, longEdge: 192, picture: frame) }).value {
                    pairs.append(pair)
                }
                try? await Task.sleep(for: .seconds(1))
            }
            camera.onFrame = nil
            NSLog("SpektraLab VF_SHOT %@", ImageDecoder.debugFitLook(pairs))
        }
        // Timing: open the first N photos one after another (logs "SpektraLab timing open").
        if let n = environment["SPEKTRAFILM_UI_TEST_OPEN_EACH"].flatMap(Int.init) {
            let from = environment["SPEKTRAFILM_UI_TEST_OPEN_FROM"].flatMap(Int.init) ?? 0
            for photo in model.library.dropFirst(from).prefix(n) {
                if environment["SPEKTRAFILM_UI_TEST_WARM"] == "1" {
                    await model.warmPreviewFrame(photo.id)       // as the viewer does while a photo is shown
                    try? await Task.sleep(for: .seconds(1))
                }
                await model.openLibraryPhoto(photo.id)
                try? await Task.sleep(for: .seconds(1.5))
                model.closeEditor()
                try? await Task.sleep(for: .seconds(2.5))
            }
            NSLog("SpektraLab timing: OPEN_EACH done")
        }
    }
}

extension EditorView {
    /// Masks of made-up layers over the open picture, written as PNG overlays to tmp/ (copy them off with devicectl).
    func localCheck() async {
        guard let source = model.layer2Source, let blend = LocalBlend.shared else { NSLog("SpektraLab local check: no source"); return }
        func part(_ kind: LocalAdjustment.Kind, _ combine: LocalAdjustment.Combine = .add, _ set: (inout MaskPart) -> Void = { _ in }) -> MaskPart {
            var p = MaskPart(kind: kind, combine: combine); set(&p); return p
        }
        let diagonal = BrushStroke(radius: 0.05, hardness: 0.5, flow: 1, points: [0.1, 0.1, 0.5, 0.5, 0.9, 0.9])
        let crossing = BrushStroke(erase: true, radius: 0.04, hardness: 1, flow: 1, points: [0.1, 0.9, 0.9, 0.1])
        let soft = BrushStroke(radius: 0.08, hardness: 0, flow: 0.3, points: [0.2, 0.8, 0.8, 0.8])
        let cases: [(String, [MaskPart])] = [
            ("lum", [part(.luminance)]),
            ("lum-dark", [part(.luminance) { $0.lumLow = 0; $0.lumHigh = 0.25 }]),
            ("brush", [part(.brush) { $0.strokes = [diagonal, soft] }]),
            ("brush-erase", [part(.brush) { $0.strokes = [diagonal, crossing] }]),
            ("lum-and-top", [part(.luminance), part(.linear, .intersect)]),
            ("radial-minus-brush", [part(.radial), part(.brush, .subtract) { $0.strokes = [diagonal] }]),
            ("linear-plus-radial", [part(.linear), part(.radial, .add) { $0.cx = 0.5; $0.cy = 0.8; $0.rx = 0.2; $0.ry = 0.15 }]),
        ]
        let folder = FileManager.default.temporaryDirectory
        for (name, parts) in cases {
            var l = LocalAdjustment(); l.mask = parts
            let image = await Task.detached { blend.overlay(source, l) }.value
            guard let image, let data = UIImage(cgImage: image).pngData() else { NSLog("SpektraLab local check %@: no image", name); continue }
            try? data.write(to: folder.appendingPathComponent("local-\(name).png"))
            // Mean alpha = mean coverage × 140/255.
            var sum = 0.0
            if let bytes = image.dataProvider?.data as Data? {
                for i in stride(from: 3, to: bytes.count, by: 4) { sum += Double(bytes[i]) }
                sum /= Double(bytes.count / 4) * 140
            }
            NSLog("SpektraLab local check %@: %dx%d, mean coverage %.3f", name, image.width, image.height, sum)
        }
        // A whole pass with a luminance layer pulled down a stop, to see the blend itself.
        var dark = LocalAdjustment(); dark.mask = [part(.luminance)]; dark.exposure = -1.5
        if let r = Layer2Renderer.shared,
           let picture = try? await Task.detached(operation: { try r.image(source, Adjustments(), locals: [dark], space: Layer2Renderer.previewSpace) }).value,
           let data = UIImage(cgImage: picture).jpegData(compressionQuality: 0.9) {
            try? data.write(to: folder.appendingPathComponent("local-blend.jpg"))
            NSLog("SpektraLab local check blend: %dx%d written", picture.width, picture.height)
        }
    }

    func runTestHooks() async {
        if let film = test("FILM") { model.filmChanged(film); await pause(2) }
        if let step = test("HISTORY_TO").flatMap(Int.init) { model.goBack(to: step); await pause(2) }
        if let paper = test("PAPER") { model.paperChanged(paper); await pause(2) }
        if let gate = test("GATE") { model.setOverscanFormat(gate) }
        if test("BORDER") == "1" { model.setFilmBorderEnabled(true); await pause(8) }
        if test("DATE") == "1" { model.setDateBackEnabled(true); await pause(6) }
        if let ev = test("EXPOSURE").flatMap(Double.init) {
            model.parameterChanged(FilmParam.exposureCompensation.key, ev)
            await pause(8)
        }
        if test("IMMERSIVE") == "1" { immersive = true }
        if let format = test("EXPORT").flatMap(ExportFormat.init(rawValue:)) {   // to a file, never Photos
            let kept = model.exportOptions
            defer { model.exportOptions = kept }   // the owner's own export settings come back
            model.exportOptions.format = format
            model.exportOptions.destination = .files
            model.refreshExportEstimate()
            await pause(6)
            await model.export()
            NSLog("SpektraLab export note: %@ (estimate %@)", model.statusText,
                  model.exportEstimate?.bytes.map { ExportSheet.format(bytes: $0) } ?? "-")
        }
        if test("GRID") == "1" { await pause(3); model.startFilmGrid() }   // every film's card, mean RGB logged
        if test("LOCAL_CHECK") == "1" { await localCheck() }   // reads the open photo, changes nothing
        if test("LOCAL_DEMO") == "1" {
            // A brush layer with one stroke, the 局部 tool open on it for 20 s (screenshot), then the photo's own layers back.
            let kept = model.recipe.localAdjustments
            var l = LocalAdjustment(); l.exposure = 1
            var b = MaskPart(kind: .brush)
            b.strokes = [BrushStroke(radius: 0.04, hardness: 0.5, flow: 1, points: [0.2, 0.3, 0.5, 0.45, 0.8, 0.35])]
            l.mask = [b]
            model.edit { $0.localAdjustments = (kept ?? []) + [l] }
            model.selectedLocal = l.id
            model.selectedLocalPart = 0
            stage = .finish
            chosenTool[.finish] = "local"
            await pause(20)
            model.edit { $0.localAdjustments = kept }
            model.selectedLocal = nil
        }
        if let x = test("ZOOM").flatMap(Double.init) { zoom = min(max(CGFloat(x), 1), 4); savedZoom = zoom }
    }
}
#endif
