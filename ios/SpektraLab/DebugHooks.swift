//  DebugHooks.swift — launch-time hooks for testing on a device (Debug builds only). Each is an environment
//  variable given at launch: `DEVICECTL_CHILD_<NAME>=… xcrun devicectl device process launch …`.
//
//  Root (`ContentView`), only when some SPEKTRAFILM_UI_TEST* variable is set:
//    _PATH=<file,file…>    import the files the library does not have, then open the first photo
//    _IMPORT_ONLY=1        do not open the first photo
//    _PHOTO=i              open the library's i-th photo instead of the first
//    _WINDOW=375x647       the app's window that size (an iPhone SE's without its status bar), sheets and covers too
//    _LIBRAW_CHECK=n       Core Image vs LibRaw on n RAWs of the Photos RAW album and the library (log)
//    _VF_SHOT=n            viewfinder vs n ProRAW shots (log)
//    _OPEN_EACH=n          open and close n photos (_OPEN_FROM=i, _WARM=1) and log the timings
//    _BENCH=<json>         full renders of a made-up frame, time and memory in the log; touches no photo:
//                          [{"w":8064,"h":5376,"delta":{"film_stock":"kodak_portra_400"},"save":"name"}, …]
//                          "turns":20: so many exposure changes first, each with its picture, as a slider makes them;
//                          "written": what iOS counts as written to disk meanwhile
//    _FINDER=<file>        the camera page with that picture (in tmp/, upright, 3:4) in place of what the lens sees, for a
//                          screenshot; the lenses are the phone's own, shutter and ISO made up, nothing is shot
//    _PAPERS=1             the camera page with its shelf open and the 相纸 list over it
//    _BURST=<n>            with _LIBRARY=scratch: the camera page, the shutter pressed n times 150 ms apart; the log has
//                          each shot's exposure against its press; what was shot is removed again; _BURST_ON=front|13|100 another lens
//    _PLACE=<lat>,<lon>    拍摄地点 as if the phone were there, without the permission (the setting itself by argument:
//                          -SpektraLab.cameraPlace '<true/>'); what each shot's file then says is in the log of _BURST
//    _TIMER=3|10           with _BURST: the self-timer set, so the press starts it
//    _DARKROOM=1|play  the darkroom of the first roll waiting; play: gone through by itself, one print made; with _LIBRARY=scratch only
//    _SHELF=1              the shelf with the rolls waiting
//    _ROLL=1|play|shoot    一卷: opened; a roll of 12 going through by itself, frame times logged; with _LIBRARY=scratch a roll of 3 really
//                          taken, each picture's file, size, exposure and look in the log
//    _CLIP=<file>, _SHOOT_CLIP=<s>  拍完再冲 with a made-up recording, or a real one on a phone; see Video/ClipCheck.swift
//    _VIDEO_MODES=1             the camera through every kind of 视频 and back, on every lens; nothing is recorded
//    _ORIGINAL_CHECK=n     原图 of the first n photos, by the viewer's way and the editor's: size and time, or why not; changes nothing
//    _LEVEL_CHECK=n        gravity (Apple's maker note) against the straight lines in n of the library's iPhone photos, and the motion
//                          sensors at rest: is the level off? Reads only what is on the phone, logs angles, changes nothing
//    _TILT=<x>,<y>         gravity along the screen's right and up, for the camera's level (0.0122,-0.9999 = 0.7° off; 0.1,-0.1 = flat)
//    _FIND_CHECK=n         自动查找 over n photos of the library, dust then scratches: time, memory, how many; changes nothing
//    _LIBRARY=scratch      an empty library in tmp/ in place of the owner's (a phone's photos stay out of it); with _PATH=<file in
//                          tmp/> to bring a photo in, and _EXPORT, after which both are removed
//    _OLD=1                iOS 17's ways on a newer system (`OlderSystems.swift`): the picture's touches, no film camera; HDR stays
//    _TOUR=<rounds>        every page and panel opened and left by itself, how long the main thread kept each one's frames waiting in the
//                          log (and as signposts for xctrace); with _LIBRARY=scratch and a few photos by _PATH, _IMPORT_ONLY=1
//    _TOUR_ONLY=cards      of it only the camera's two cards, up and down, each round
//    _FRAME=<n>            the camera's next frame number (what an import by _PATH moved on, put back)
//  Editor (`EditorView`), on the open photo — these CHANGE it; _HISTORY_TO=0 takes it back:
//    _EXPORT=<heif|jpeg|tiff16|png>[,…] export the open photo to files, logging estimate vs real size (_EXPORT_MP=<n>[,…] megapixels, each)
//    _CROP=<json>  _RECIPE=<json>  fields laid over a whole crop / the open photo's recipe, e.g. {"turns":1}, {"hdr":true}
//    _LOCAL_CHECK=1        局部 masks (luminance, brush, joined parts) of the open photo as PNGs in tmp/, coverage logged
//    _LOCAL_DEMO=1         a brush layer on the open photo with the 局部 tool open for 20 s, then removed again
//    _GRID=1               the film grid over every film, each card's mean RGB in the log (changes nothing)
//    _FILM=<id>  _PAPER=<id>  _GATE=<id>  _BORDER=1  _DATE=1  _EXPOSURE=<ev>  _HISTORY_TO=<step>  _ZOOM=<x>  _PAN=<x,y points>  _IMMERSIVE=1
//    _TOOL=<id>            the deck on that tool (repair, crop, curve, local …), before the zoom
//    _DETAIL_CHECK=1|dump  the zoom's detail against the preview under it, block by block, in the log; dump: both into tmp/

#if DEBUG
import CoreLocation
import CoreMotion
import OSLog
import Photos
import SwiftUI
import UniformTypeIdentifiers
import Vision

private let testEnvironment = ProcessInfo.processInfo.environment

enum DebugHooks {
    /// _FINDER: the picture every camera frame is swapped for; the page then stands upright and reads as on a sunny day.
    nonisolated(unsafe) static let finder: CVPixelBuffer? = test("FINDER").flatMap { pixels(of: .temporaryDirectory.appending(path: $0)) }
    /// _PAPERS
    static let papers = test("PAPERS") == "1"
    /// _TILT: gravity along the screen's right and up, as the level is to read it.
    static let tilt: [Double]? = test("TILT")?.split(separator: ",").compactMap { Double($0) }
    /// The same picture as a file: what 一卷 takes with it.
    static var finderFile: Data? { test("FINDER").flatMap { try? Data(contentsOf: .temporaryDirectory.appending(path: $0)) } }
    /// _LIBRARY=scratch: an empty library in tmp/ in place of the owner's, which is not even opened.
    static let scratchLibrary: URL? = test("LIBRARY") == "scratch" ? .temporaryDirectory.appending(path: "scratch-library", directoryHint: .isDirectory) : nil
}

/// _TOUR: a page is told what to do by name, as a finger would.
extension Notification.Name { static let tour = Notification.Name("SpektraLab.tour") }
extension View {
    func onTour(_ act: @escaping (String) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .tour)) { if let what = $0.object as? String { act(what) } }
    }
}

@MainActor final class Tour: NSObject {
    private var link: CADisplayLink?
    private var last = 0.0, gaps: [Double] = []
    /// How often the camera's whole page was worked out in this step.
    static var drawn = 0
    private let signs = OSSignposter(subsystem: "com.spektracam", category: .pointsOfInterest)

    override init() {
        super.init()
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }
    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        gaps.append(now - last)
        last = now
    }

    func step(_ name: String, for seconds: Double = 0.6, rest: Double = 0.35, _ act: () -> Void) async {
        await pause(rest)
        let sign = signs.beginInterval("tour", "\(name)")
        gaps = []; last = CACurrentMediaTime(); Self.drawn = 0
        act()
        let own = CACurrentMediaTime() - last
        await pause(seconds)
        signs.endInterval("tour", sign)
        let frame = link?.duration ?? 1 / 60, late = gaps.filter { $0 > frame * 1.6 }
        var at = 0.0, when = [String]()          // where in the step: one at its start is only a later start, one in the middle a stumble
        for g in gaps { if g > frame * 1.6 { when.append(String(format: "%.0f+%.0f", at * 1000, g * 1000)) }; at += g }
        NSLog("SpektraLab tour: %@ — longest %.0f ms, late %.0f ms in %d of %d frames (%.0f Hz), the call itself %.0f ms, the camera's page drawn %d times: %@", name,
              (gaps.max() ?? 0) * 1000, late.reduce(0) { $0 + $1 - frame } * 1000, late.count, gaps.count, 1 / frame, own * 1000, Self.drawn, when.joined(separator: " "))
    }
    func tell(_ what: String, as name: String? = nil, for seconds: Double = 0.6) async {
        await step(name ?? what, for: seconds) { NotificationCenter.default.post(name: .tour, object: what) }
    }
    /// Something moved a little every frame, as by a finger.
    func move(_ name: String, frames: Int = 60, _ by: (Int) -> Void) async {
        await pause(0.6)
        gaps = []; last = CACurrentMediaTime()
        for i in 0..<frames { by(i); await pause(1.0 / 120) }
        let frame = link?.duration ?? 1 / 60, late = gaps.filter { $0 > frame * 1.6 }
        NSLog("SpektraLab tour: %@ — longest %.0f ms, late %.0f ms in %d of %d frames (%.0f Hz)", name,
              (gaps.max() ?? 0) * 1000, late.reduce(0) { $0 + $1 - frame } * 1000, late.count, gaps.count, 1 / frame)
    }

    private static func wall(in vc: UIViewController?) -> PhotoGridController? {
        guard let vc else { return nil }
        if let w = vc as? PhotoGridController { return w }
        for c in vc.children { if let w = wall(in: c) { return w } }
        return nil
    }

    func run(_ model: ViewModel) async {
        await pause(3)
        for _ in 0..<600 where !model.engineIdle { await pause(0.1) }       // the photos just brought in are developed first
        await pause(1)
        let root = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first?.rootViewController
        func wall() -> PhotoGridController? { Self.wall(in: root) }
        for round in 1...(Int(test("TOUR") ?? "") ?? 1) {
            NSLog("SpektraLab tour: round %d", round)
            await step("nothing") {}
            if test("TOUR_ONLY") == "cards" {
                if round == 1 { await tell("go:camera", for: 2); await pause(2) }
                await tell("camera:shelf"); await tell("camera:shelf", as: "camera:shelf closes")
                await tell("camera:params"); await tell("camera:params", as: "camera:params closes")
                continue
            }
            if let w = wall() {
                let top = w.scroll.contentOffset.y
                await move("wall scrolls") { i in w.scroll.contentOffset.y = top + CGFloat(i < 30 ? i : 60 - i) * 6 }
                await step("wall finer") { _ = w.zoom(1, at: CGPoint(x: 200, y: 400)) }
                await step("wall coarser") { _ = w.zoom(-1, at: CGPoint(x: 200, y: 400)) }
                await tell("wall:select"); await tell("wall:select", as: "wall:select off")
                await step("viewer opens") { w.activate(0) }
                await tell("viewer:drag"); await tell("viewer:next"); await tell("viewer:chrome"); await tell("viewer:chrome", as: "viewer:chrome on")
                await tell("viewer:close", as: "viewer closes")
                await step("viewer opens again") { w.activate(0) }
                await tell("viewer:edit", as: "viewer to editor", for: 2.5)
            }
            for what in ["stage:frame", "stage:lens", "stage:develop", "stage:film", "stage:paper", "stage:finish", "tool:finish:curve", "tool:finish:balance", "balance:large", "balance:large", "tool:finish:local", "tool:finish:light"] { await tell(what, for: 0.6) }
            await tell("editor:slide", as: "editor slider", for: 1.2)
            await tell("editor:film", as: "editor another film", for: 1.5)
            await tell("editor:tall"); await tell("editor:tall", as: "editor:tall back")
            await tell("editor:full"); await tell("editor:full", as: "editor:full back")
            await tell("editor:export", for: 1.5); await tell("editor:export", as: "editor:export closes")
            await tell("editor:crop", for: 1.5); await tell("editor:crop", as: "editor:crop closes")
            await tell("editor:close", as: "editor closes", for: 1.5)
            await pause(2)
            await tell("go:camera", for: 2); await tell("camera:shelf"); await tell("camera:shelf", as: "camera:shelf closes")
            await tell("camera:params"); await tell("camera:params", as: "camera:params closes")
            await tell("go:library", as: "camera closes", for: 1.2)
            await tell("go:table", for: 1.5); await tell("go:library", as: "table closes", for: 1.2)
            await tell("wall:settings", for: 1.2); await tell("wall:settings", as: "wall:settings closes")
            await tell("go:roll", for: 3); await tell("go:library", as: "roll closes", for: 1.2)
        }
        if let scratch = DebugHooks.scratchLibrary {
            for used in [scratch] + (test("PATH") ?? "").split(separator: ",").map({ URL.temporaryDirectory.appending(path: String($0)) }) { try? FileManager.default.removeItem(at: used) }
        }
        NSLog("SpektraLab tour: done")
    }
}

extension DebugHooks {
    /// Over the scratch library a finished video stays in tmp/ to be looked at, instead of going to Photos.
    static func keep(_ print: URL) {
        let to = URL.temporaryDirectory.appending(path: "clip-print.mov")
        try? FileManager.default.removeItem(at: to)
        try? FileManager.default.copyItem(at: print, to: to)
    }

    /// _ROLL=shoot: 1 = exposed and focused as the finder says, 2 = the same two stops over, 3 = the ring as far off as it goes, at f/2.
    @available(iOS 18.0, *) @MainActor static func setRings(_ s: RollStage) {
        guard let m = s.meter, let n = s.state.frame else { return }
        s.stop = n == 3 ? 0 : 3
        let at = (0...100).map { Float($0) / 100 }.min { abs(RollMeter.nearness(ring: Double($0)) - m.subject) < abs(RollMeter.nearness(ring: Double($1)) - m.subject) } ?? 0
        s.distance = n == 3 ? (m.subject > 0.7 ? 0 : 1) : at
        let film = s.speedOfFilm, times = RollCamera.shutters.compactMap(Double.init)
        let right = times.indices.min { abs(m.error(seconds: 1 / times[$0], stop: s.aperture, speed: film)) < abs(m.error(seconds: 1 / times[$1], stop: s.aperture, speed: film)) } ?? 3
        s.speed = min(right + (n == 2 ? 2 : 0), times.count - 1)
    }

    /// The mean brightness of a picture (0…1) and how much neighbouring pixels differ in it (its sharpness).
    private static func measure(_ picture: UIImage) -> (mean: Double, detail: Double) {
        guard let cg = picture.cgImage else { return (0, 0) }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes { b in
            CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var sum = 0, step = 0
        for y in 0..<h { for x in 1..<w { let v = Int(px[y * w + x]); sum += v; step += abs(v - Int(px[y * w + x - 1])) } }
        return (Double(sum) / Double(w * h) / 255, Double(step) / Double(w * h) / 255)
    }

    /// _ROLL=shoot: what the roll left on the (scratch) wall.
    @MainActor static func rollDone(_ model: ViewModel?) async {
        guard let model, scratchLibrary != nil else { return }
        await pause(5)
        for r in model.capture.rolls { await model.lab(r.id) }
        while model.developPending > 0 { await pause(0.5) }
        for p in model.library {
            let props = CGImageSourceCreateWithURL(model.originalURL(for: p) as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
            let exif = props?[kCGImagePropertyExifDictionary] as? [CFString: Any]
            let seen = measure(p.picture)
            NSLog("SpektraLab roll: %@ mean %.3f, detail %.4f", p.name, seen.mean, seen.detail)
            NSLog("SpektraLab roll: %@ %@ %dx%d aspect %.2f, %@ s ISO %@, crop %.3f x %.3f, %+.1f EV, frame %d, wall picture %.0fx%.0f", p.name, p.fileName.suffix(4).description, p.pixelWidth, p.pixelHeight, p.sourceAspect,
                  "\(exif?[kCGImagePropertyExifExposureTime] ?? "?")", "\((exif?[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first ?? 0)", p.crop?.width ?? 1, p.crop?.height ?? 1,
                  p.recipe.params[FilmParam.exposureCompensation.key] ?? 0, p.frameNumber ?? 0, p.thumbnail.size.width, p.thumbnail.size.height)
        }
        NSLog("SpektraLab roll: done, %d on the wall, %d left on the film", model.library.count, model.rollShots.count)
    }

    /// _TIMER
    static var timer: Int { test("TIMER").flatMap(Int.init) ?? 0 }

    /// _PLACE
    static var place: CLLocation? {
        guard let p = test("PLACE")?.split(separator: ",").compactMap({ Double($0) }), p.count == 2 else { return nil }
        return CLLocation(coordinate: .init(latitude: p[0], longitude: p[1]), altitude: 12, horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: .now)
    }

    /// _BURST: fast presses on the camera page.
    @MainActor static func burst(_ model: ViewModel, flip: () -> Void, press: () -> Void) async {
        guard let n = test("BURST").flatMap(Int.init), let scratch = scratchLibrary else { return }
        let frame = CameraBody.nextFrame, camera = CameraController.shared
        await pause(3)
        let on = test("BURST_ON")
        if on == "front" { flip() } else if let lens = camera.lenses.first(where: { "\($0.millimetres)" == on }) { camera.use(lens.device) }
        await pause(1.5)
        for i in 1...max(n, 1) {
            NSLog("SpektraLab BURST press %d", i)
            press()
            await pause(0.15)
        }
        await pause(6 + Double(timer))
        while model.developPending > 0 { await pause(1) }
        NSLog("SpektraLab BURST done, %d on the wall", model.library.count)
        for p in model.library {
            let file = CGImageSourceCreateWithURL(model.originalURL(for: p) as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
            let gps = file?[kCGImagePropertyGPSDictionary] as? [String: Any] ?? [:]
            NSLog("SpektraLab BURST %@ %dx%d place: %@", p.fileName, p.pixelWidth, p.pixelHeight, gps.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", "))
        }
        UserDefaults.standard.set(frame, forKey: "SpektraLab.nextFrame")
        try? FileManager.default.removeItem(at: scratch)
    }
}

private func test(_ name: String) -> String? {
    testEnvironment["SPEKTRAFILM_UI_TEST_" + name].flatMap { $0.isEmpty ? nil : $0 }
}

/// What iOS counts as this app's writes to disk so far, in MB (its 1 GB-a-day report goes by it). Not in the iOS headers.
private func writtenMB() -> Double {
    typealias Usage = @convention(c) (pid_t, Int32, UnsafeMutableRawPointer) -> Int32
    var usage = rusage_info_v4()
    guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_pid_rusage"),
          unsafeBitCast(found, to: Usage.self)(getpid(), RUSAGE_INFO_V4, &usage) == 0 else { return .nan }
    return Double(usage.ri_logical_writes) / 1_048_576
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

/// A picture as a camera frame (FINDER).
private func pixels(of file: URL) -> CVPixelBuffer? {
    guard let picture = CIImage(contentsOf: file) else { return nil }
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(picture.extent.width), Int(picture.extent.height), kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &buffer)
    guard let buffer else { return nil }
    CIContext().render(picture, to: buffer)
    return buffer
}

private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

/// _WINDOW: the app's window that small, in the middle of the screen: a small phone's layout, sheets and covers too. 440x956x34: and a
/// home indicator's strip at its foot.
@MainActor private func shrinkWindow() {
    let n = (test("WINDOW") ?? "").split(separator: "x").compactMap { Double($0) }
    guard n.count >= 2, let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene, let window = scene.windows.first else { return }
    let screen = window.screen.bounds
    window.frame = CGRect(x: (screen.width - n[0]) / 2, y: (screen.height - n[1]) / 2, width: n[0], height: n[1])
    window.clipsToBounds = true
    if n.count > 2 { window.rootViewController?.additionalSafeAreaInsets.bottom = n[2] }      // a phone's home indicator
}

extension ContentView {
    func runTestHooks() async {
        guard testEnvironment.keys.contains(where: { $0.hasPrefix("SPEKTRAFILM_UI_TEST") }) else { return }
        shrinkWindow()
        if let n = test("FRAME").flatMap(Int.init) { UserDefaults.standard.set(n, forKey: "SpektraLab.nextFrame") }
        let frame = CameraBody.nextFrame
        for path in test("PATH")?.split(separator: ",") ?? [] {
            let file = path.hasPrefix("/") ? URL(fileURLWithPath: String(path)) : .temporaryDirectory.appending(path: String(path))
            if !model.library.contains(where: { $0.importedFrom?.hasPrefix(file.lastPathComponent + "|") == true }) { await model.importFile(from: file) }
        }
        if DebugHooks.scratchLibrary != nil { UserDefaults.standard.set(frame, forKey: "SpektraLab.nextFrame") }
        let index = test("PHOTO").flatMap(Int.init) ?? 0
        if test("IMPORT_ONLY") != "1", model.library.indices.contains(index) {
            await model.openLibraryPhoto(model.library[index].id)
        }
        let environment = testEnvironment
        if let json = test("BENCH") { await bench(json) }
        if test("TOUR") != nil { await Tour().run(model) }
        if test("CLIP") != nil { await DebugHooks.clip(model) }
        if let n = test("FIND_CHECK").flatMap(Int.init) { await findCheck(n) }
        if let n = test("LEVEL_CHECK").flatMap(Int.init) { await levelCheck(n) }
        if let n = test("ORIGINAL_CHECK").flatMap(Int.init) { await originalCheck(n) }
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
            for photo in model.library where photo.isRAW && photo.assetID == nil {
                sources.append((photo.name, { [model] in
                    guard let data = try? await model.originalData(for: photo), let type = photo.typeIdentifier.flatMap(UTType.init) else { return nil }
                    return (data, type)
                }))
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
                        let started = CACurrentMediaTime(), full = ExportWriter.pixelSize(of: data) ?? (0, 0)
                        let ms = (CACurrentMediaTime() - started) * 1000, own = CIRAWFilter(imageData: data, identifierHint: type.identifier)?.nativeSize ?? .zero
                        return String(format: "full %dx%d (%.0f ms, Core Image %.0fx%.0f), CI %dx%d LibRaw %dx%d aspect ratio %.4f exposure %+.2f EV",
                                      full.width, full.height, ms, own.width, own.height, ci.width, ci.height, lr.width, lr.height, aspect, ev)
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
        if DebugHooks.finder != nil || DebugHooks.papers || test("BURST") != nil || test("SHOOT_CLIP") != nil || test("VIDEO_MODES") != nil { model.cameraRequested = true }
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

extension ContentView {
    /// The level against pictures: how far gravity says the phone was turned, and how far the picture's own lines are.
    func levelCheck(_ n: Int) async {
        let motion = CMMotionManager()
        motion.startAccelerometerUpdates(); motion.startDeviceMotionUpdates()
        try? await Task.sleep(for: .seconds(1))
        for _ in 0..<5 {
            if let a = motion.accelerometerData?.acceleration, let g = motion.deviceMotion?.gravity {
                NSLog("SpektraLab LEVEL now: gravity %.4f %.4f %.4f, accelerometer %.4f %.4f %.4f", g.x, g.y, g.z, a.x, a.y, a.z)
            }
            try? await Task.sleep(for: .seconds(0.2))
        }
        motion.stopAccelerometerUpdates(); motion.stopDeviceMotionUpdates()
        var seen = 0
        for photo in model.library where seen < n {
            if let id = photo.assetID {          // never fetched from iCloud for this
                guard let asset = PhotoAssets.asset(id), await !PhotoAssets.head(asset, bytes: 1).isEmpty else { continue }
            }
            guard let data = try? await model.originalData(for: photo) else { continue }
            let line = await Task.detached(priority: .userInitiated) { () -> String? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let g = (all[kCGImagePropertyMakerAppleDictionary] as? [String: Any])?["8"] as? [Double], g.count == 3,
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1024] as CFDictionary) else { return nil }
                let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any], angle = atan2(g[0], -g[1]) * 180 / .pi
                let fit = AutoUpright.fit(image, turns: 0), horizon = VNDetectHorizonRequest()
                try? VNImageRequestHandler(cgImage: image).perform([horizon])
                return String(format: "roll %.2f, lean %.2f, size %.2f, lines %.2f (%d) kv %.2f kh %.2f, horizon %@, %@, turned %d", angle - (angle / 90).rounded() * 90,
                              hypot(g[0], g[1]), hypot(hypot(g[0], g[1]), g[2]), fit?.angle ?? .nan, fit?.guides ?? 0, fit?.keystoneV ?? 0, fit?.keystoneH ?? 0,
                              horizon.results?.first.map { String(format: "%.2f", $0.angle * 180 / .pi) } ?? "-",
                              exif?[kCGImagePropertyExifLensModel] as? String ?? "?", Int((angle / 90).rounded()) * 90)
            }.value
            guard let line else { continue }
            seen += 1
            NSLog("SpektraLab LEVEL photo: %@", line)
        }
        NSLog("SpektraLab LEVEL done, %d photos", seen)
    }

    /// 原图 as the viewer and the editor make it.
    func originalCheck(_ n: Int) async {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        for (i, photo) in model.library.prefix(n).enumerated() {
            let what = "\(i) \(photo.typeIdentifier ?? "?")\(photo.assetID == nil ? "" : " linked")\(photo.pair == nil ? "" : " pair")\(photo.recipe.filmBorderEnabled ? " edge" : "")"
            guard await model.originalIsHere(photo) else { NSLog("SpektraLab ORIGINAL %@: not in Photos, or in iCloud only", what); continue }
            let t0 = CACurrentMediaTime(), data: Data
            do { data = try await model.originalData(for: photo) } catch { NSLog("SpektraLab ORIGINAL %@: UNREADABLE %@", what, "\(error)"); continue }
            let t1 = CACurrentMediaTime(), view = await model.originalPreview(for: photo.id), t2 = CACurrentMediaTime()
            let edit = await ViewModel.originalTexture(data, hint: photo.typeIdentifier.flatMap(UTType.init), crop: photo.crop ?? FrameCrop(), device: device)
            NSLog("SpektraLab ORIGINAL %@ (%@): %d MB read %.2f s, viewer %@ %.2f s, editor %@ %.2f s", what, ViewModel.captureInfo(data, type: photo.typeIdentifier.flatMap(UTType.init)).camera ?? "no EXIF", data.count >> 20, t1 - t0, view.map { "\($0.size)" } ?? "NONE",
                  t2 - t1, edit.map { "\($0.width)x\($0.height)" } ?? "NONE", CACurrentMediaTime() - t2)
        }
        NSLog("SpektraLab ORIGINAL done")
    }

    /// 自动查找 on the library's photos as `findRepairs` does it, without putting anything into a look.
    func findCheck(_ n: Int) async {
        for photo in model.library.prefix(n) {
            guard let data = try? await model.originalData(for: photo) else { continue }
            let hint = photo.typeIdentifier.flatMap(UTType.init)
            let line = await Task.detached(priority: .userInitiated) { () -> String in
                let start = Int(os_proc_available_memory() >> 20), watch = MemoryLowWater(), t0 = CACurrentMediaTime()
                let size = ExportWriter.pixelSize(of: data) ?? (0, 0), source = PixelSize(width: size.0, height: size.1), edge = Repairs.searchEdge
                guard let frame = try? ImageDecoder.decode(data: data, maxLongEdge: edge, typeHint: hint) else { return "no decode" }
                let t1 = CACurrentMediaTime()
                func count(_ scratches: Bool, _ grade: Double) -> Int {
                    Repairs.search(frame, scratches: scratches, kept: [], room: Repairs.maxSpots, sensitivity: grade, source: source).spots.count
                }
                let dust = count(false, 50), t2 = CACurrentMediaTime()
                let lines = [25.0, 50, 75].map { count(true, $0) }, t3 = CACurrentMediaTime()
                return String(format: "%dx%d at %d (%dx%d): decode %.2f s; dust %d in %.2f s; scratches %@ in %.2f s each; free %d MB, lowest %d", size.0, size.1, edge,
                              frame.width, frame.height, t1 - t0, dust, t2 - t1, "\(lines)", (t3 - t2) / 3, start, watch.stop())
            }.value
            NSLog("SpektraLab FIND_CHECK %@: %@", photo.name, line)
        }
        NSLog("SpektraLab FIND_CHECK done")
    }

    /// Full renders of a made-up frame on the app's engine: the time and the lowest free memory of each, and what the
    /// engine holds afterwards (`spk_memory_report`), in the log. `save` writes the 16-bit rows to tmp/<name>.rgba16.
    func bench(_ json: String) async {
        struct Job: Decodable { let w: Int; let h: Int; let delta: [String: ParamValue]; let tier: String?; let save: String?; let twice: Bool?; let turns: Int? }
        guard let engine = model.engine, let jobs = try? JSONDecoder().decode([Job].self, from: Data(json.utf8)) else {
            NSLog("SpektraLab BENCH: no engine or unreadable jobs"); return
        }
        UIApplication.shared.isIdleTimerDisabled = true
        for (i, job) in jobs.enumerated() {
            repeat { await pause(1) } while UIApplication.shared.applicationState != .active   // no GPU work behind another app
            do {
                let line = try await engine.perform { () -> String in
                    engine.trimPool()
                    let start = Int(os_proc_available_memory() >> 20)
                    let watch = MemoryLowWater(), written = writtenMB()
                    var frame = DecodedFrame.bench(width: job.w, height: job.h)
                    try frame.withUnsafeBufferPointer {
                        _ = try engine.open(pixels: EnginePixels(data: $0.baseAddress!, width: job.w, height: job.h), params: job.delta)
                    }
                    frame = []
                    try engine.solve()
                    let opened = Int(os_proc_available_memory() >> 20)
                    for turn in 0..<(job.turns ?? 0) {
                        try engine.setParams(["exposure_compensation_ev": .number(Double(turn % 9) / 10)])
                        try engine.solve()
                        _ = try engine.render(tier: "live", reprint: false)
                    }
                    let t = Date()
                    var picture: RenderedBitmap? = try engine.renderBitmap(tier: job.tier ?? "full", reprint: false)
                    let seconds = Date().timeIntervalSince(t)
                    var again = 0.0
                    if job.twice == true { picture = nil; let t = Date(); picture = try engine.renderBitmap(tier: job.tier ?? "full", reprint: false); again = Date().timeIntervalSince(t) }
                    let low = watch.stop(), px = Double(job.w * job.h)
                    let held = engine.memoryReport(), nodes = engine.nodeTimings()
                    if let name = job.save, let rows = picture?.cgImage.dataProvider?.data as Data? {
                        try? rows.write(to: FileManager.default.temporaryDirectory.appending(path: name + ".rgba16"))
                    }
                    let size = "\(picture?.width ?? 0)x\(picture?.height ?? 0) stride \((picture?.cgImage.bytesPerRow ?? 0) / 8)"
                    picture = nil
                    let trimmed = engine.trimPool() >> 20
                    return String(format: "%dx%d → %@: %.2f s (again %.2f), free %d MB, open %d, lowest %d, used %d MB = %.0f B/px; trimmed %d MB, free after %d, written %.1f MB; %@; %@",
                                  job.w, job.h, size, seconds, again, start, opened, low, start - low,
                                  Double(start - low) * 1_048_576 / px, trimmed, Int(os_proc_available_memory() >> 20), writtenMB() - written, held, nodes)
                }
                NSLog("SpektraLab BENCH %d: %@", i, line)
            } catch { NSLog("SpektraLab BENCH %d: FAILED %@", i, error.localizedDescription) }
        }
        NSLog("SpektraLab BENCH done")
    }
}

private extension DecodedFrame {
    /// A gradient with blocks of noise and lamps far over white, float RGB.
    static func bench(width w: Int, height h: Int) -> [Float] {
        var a = [Float](repeating: 0, count: w * h * 3)
        a.withUnsafeMutableBufferPointer { p in
            nonisolated(unsafe) let p = p
            DispatchQueue.concurrentPerform(iterations: h) { y in
                var seed = UInt32(truncatingIfNeeded: (y / 8) &* 7919 &+ 17)
                var noise: Float = 1
                for x in 0..<w {
                    if x % 8 == 0 { seed = seed &* 1664525 &+ 1013904223; noise = 1 + 0.3 * (Float(seed >> 8) / 16_777_216 - 0.5) }
                    let lamp = (x / 97 + y / 131) % 61 == 0 && x % 97 < 24 && y % 131 < 24
                    let base = (0.03 + 0.5 * Float(x) / Float(w) * (1 - 0.4 * Float(y) / Float(h))) * noise
                    let i = (y * w + x) * 3
                    p[i] = lamp ? 12 : base; p[i + 1] = lamp ? 11 : base * 0.8 + 0.03; p[i + 2] = lamp ? 9 : base * 0.6 + 0.05
                }
            }
        }
        return a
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
        /// `value` with the JSON object's keys in place of its own (null: taken out).
        func patched<T: Codable>(_ value: T, _ json: String) -> T? {
            guard let now = try? JSONEncoder().encode(value),
                  let patch = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                  let all = try? JSONSerialization.jsonObject(with: now) as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: all.merging(patch) { $1 }) else { return nil }
            do { return try JSONDecoder().decode(T.self, from: data) } catch { NSLog("SpektraLab hook: %@", "\(error)"); return nil }
        }
        if let crop = test("CROP").flatMap({ patched(FrameCrop(), $0) }) { model.setCrop(crop); await pause(3) }
        if let recipe = test("RECIPE").flatMap({ patched(model.recipe, $0) }) { model.edit { $0 = recipe }; await pause(4) }
        for name in (test("EXPORT") ?? "").split(separator: ",") {   // to a file, never Photos
            guard let format = ExportFormat(rawValue: String(name)) else { continue }
            let kept = model.exportOptions
            defer { model.exportOptions = kept }   // the owner's own export settings come back
            model.exportOptions.format = format
            model.exportOptions.destination = .files
            let sizes = test("EXPORT_MP")?.split(separator: ",").compactMap { Double($0) } ?? []
            for size in sizes.isEmpty ? [kept.size] : sizes.map(ExportSize.megapixels) {
                model.exportOptions.size = size
                model.refreshExportEstimate()
                await model.estimateTask?.value
                await model.export()
                NSLog("SpektraLab export note: %@ (estimate %@)", model.statusText,
                      model.exportEstimate?.bytes.map { ExportSheet.format(bytes: $0) } ?? "-")
                await pause(2)
                if let top = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController }).first {
                    top.dismiss(animated: false)       // the share sheet, before the next one
                    await pause(1)
                }
            }
        }
        if let scratch = DebugHooks.scratchLibrary, test("EXPORT") != nil {
            for used in [scratch] + (test("PATH") ?? "").split(separator: ",").map({ URL.temporaryDirectory.appending(path: String($0)) }) {
                try? FileManager.default.removeItem(at: used)
            }
            NSLog("SpektraLab scratch library gone")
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
        if let tool = test("TOOL").flatMap({ id in EditTool.all.first { $0.id == id } }) {
            stage = tool.stage
            chosenTool[tool.stage] = tool.id
        }
        if let x = test("ZOOM").flatMap(Double.init) { await pause(1); zoom = CGFloat(x) }     // after the page's own `showWhole`
        if let at = test("PAN")?.split(separator: ",").compactMap({ Double($0) }), at.count == 2 { pan = CGSize(width: at[0], height: at[1]) }
        fingers = PictureFingers(zoom: zoom, pan: pan)
        if test("DETAIL_CHECK") != nil { await detailCheck() }
    }

    /// The zoom's detail against the preview it lies on: means of 24 × 24 blocks, in 8-bit codes. Grain averages out, so what
    /// is left is place, exposure, 后期.
    private func detailCheck() async {
        for _ in 0..<100 where model.renderer?.detail == nil { await pause(0.2) }
        guard let detail = model.renderer?.detail, let print = model.printTexture else { NSLog("SpektraLab detail check: no detail"); return }
        func rows(_ t: MTLTexture) -> [UInt16] {
            var px = [UInt16](repeating: 0, count: t.width * t.height * 4)
            t.getBytes(&px, bytesPerRow: t.width * 8, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
            return px
        }
        func mean(_ px: [UInt16], _ t: MTLTexture, _ r: CGRect) -> SIMD3<Double> {
            let x = Int((r.minX * Double(t.width)).rounded())..<max(Int((r.maxX * Double(t.width)).rounded()), Int((r.minX * Double(t.width)).rounded()) + 1)
            let y = Int((r.minY * Double(t.height)).rounded())..<max(Int((r.maxY * Double(t.height)).rounded()), Int((r.minY * Double(t.height)).rounded()) + 1)
            var sum = SIMD3<Double>()
            for j in y where j < t.height { for i in x where i < t.width { let k = (j * t.width + i) * 4; sum += SIMD3(Double(px[k]), Double(px[k + 1]), Double(px[k + 2])) } }
            return sum / Double(x.count * y.count) / 257
        }
        let a = rows(print), b = rows(detail.texture), n = 24
        if test("DETAIL_CHECK") == "dump" {     // both as RGBA16, for a look outside
            for (name, px, t) in [("print", a, print), ("detail", b, detail.texture)] {
                try? px.withUnsafeBytes { Data($0) }.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(t.width)x\(t.height).rgba16"))
            }
        }
        var all = SIMD3<Double>(), worst = 0.0, total = 0.0
        for j in 0..<n { for i in 0..<n {
            let part = CGRect(x: Double(i) / Double(n), y: Double(j) / Double(n), width: 1 / Double(n), height: 1 / Double(n))
            let r = detail.rect
            let d = mean(b, detail.texture, part) - mean(a, print, CGRect(x: r.minX + part.minX * r.width, y: r.minY + part.minY * r.height,
                                                                          width: part.width * r.width, height: part.height * r.height))
            all += d; let m = max(abs(d.x), abs(d.y), abs(d.z)); worst = max(worst, m); total += m
        } }
        NSLog("SpektraLab detail check: %dx%d at %.3f,%.3f %.3fx%.3f; mean difference %+.2f %+.2f %+.2f, a block's %.2f, worst %.2f of 255",
              detail.texture.width, detail.texture.height, detail.rect.minX, detail.rect.minY, detail.rect.width, detail.rect.height,
              all.x / Double(n * n), all.y / Double(n * n), all.z / Double(n * n), total / Double(n * n), worst)
    }
}
#endif
