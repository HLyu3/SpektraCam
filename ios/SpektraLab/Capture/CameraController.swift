//  CameraController.swift — the cameras, shooting Apple ProRAW or HEIF, with manual exposure,
//  white balance, focus, a live histogram and readouts.
//
//  AVFoundation is touched on one serial queue (`queue`); what the page shows is published on
//  the main actor by `CameraModel`.

import AVFoundation
import CoreMotion
import UIKit

final class CameraController: NSObject, @unchecked Sendable {
    enum Format: String, CaseIterable, Identifiable {
        /// Apple ProRAW: multi-frame, denoised, partly sharpened, linear DNG.
        /// RAW: one frame of the sensor (Bayer DNG) — no fusion, denoise or sharpening.
        case proRAW, raw, heif
        var id: String { rawValue }
        var title: String {
            switch self {
            case .proRAW: "ProRAW"
            case .raw: "RAW"
            case .heif: "HEIF"
            }
        }
    }

    enum Flash: String, CaseIterable { case off, auto, on }

    struct Shot: @unchecked Sendable {
        let data: Data
        let isRAW: Bool
        /// The lens's digital zoom when shot, and the long edge asked for: a RAW the zoom did not
        /// crop comes back at that size, and the library crops it instead (`addCapturedShot`).
        var zoom: Double = 1
        var askedLongEdge = 0
    }

    /// A camera module, named by its 35 mm-equivalent focal length.
    struct Lens: Identifiable, Hashable, @unchecked Sendable {
        let device: AVCaptureDevice
        let millimetres: Int
        var id: String { device.uniqueID }
        /// Its sensor reads out a true 2× crop (a 48 MP sensor's centre at 12 MP), so twice its length is a lens of its
        /// own, not digital zoom: the 17 Pro's telephoto, every 48 MP main camera; not a 12 MP telephoto (15 Pro Max …).
        var nativeDouble: Bool { device.formats.contains { $0.secondaryNativeResolutionZoomFactors.contains(2) } }
    }

    /// What the page shows, read on the queue and handed to the main actor.
    struct Status: Sendable, Equatable {
        var shutter: Double = 0          // seconds
        var iso: Float = 0
        var bias: Float = 0
        var manual = false
        var temperature: Float = 5500
        var wbLocked = false
        var minISO: Float = 50, maxISO: Float = 3200
        var minShutter: Double = 1.0 / 8000, maxShutter: Double = 1.0 / 3
        var minBias: Float = -4, maxBias: Float = 4
        var proRAW = false               // the lens offers Apple ProRAW
        var bayer = false                // the lens offers single-frame Bayer RAW
        var flash = false
        var megapixels = 0
        /// The sizes this lens can shoot, in MP as Apple names them (12, 24, 48).
        var sizes: [Int] = []
        /// The front camera can frame portrait or landscape without turning the phone (iPhone 17's square sensor).
        var turnsFraming = false
        /// The front camera's framings' zoom factors (narrowest last); empty = no choice.
        var frontZooms: [Double] = []
        /// The preview's frames come landscape (the rotation coordinator's angle 0° / 180°): an iPad on its side, an
        /// iPhone Duo open and held upright. Portrait on a phone, the folded Duo and the open Duo held sideways — the
        /// camera sits on one half, held upright then (Camera shows a 3:4 box there).
        var framesLandscape = false
        /// 视频: what this lens records, at the size and rate asked for.
        var video = VideoSettings.Offer()
    }

    /// What the meter reads, several times a second. In a class, so that only what shows it is drawn again (`Live`): the whole page took
    /// two frames of whatever moved on it, four times a second and with every step of an exposure drag.
    @MainActor @Observable final class Meter {
        var shutter: Double = 0
        var iso: Float = 0
        var bias: Float = 0
        var temperature: Float = 5500

        func read(_ s: Status) {
            if shutter != s.shutter { shutter = s.shutter }
            if iso != s.iso { iso = s.iso }
            if bias != s.bias { bias = s.bias }
            if temperature != s.temperature { temperature = s.temperature }
        }
    }

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let video = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "SpektraLab.camera")
    private let videoQueue = DispatchQueue(label: "SpektraLab.camera.video")
    private var input: AVCaptureDeviceInput?
    private var inFlight: [Int64: PhotoDelegate] = [:]
    /// Whether a press of the shutter is taken at this moment.
    @MainActor private(set) lazy var gate = ShutterGate(output)
    private var frameCount = 0
    /// Called (on the video queue) with 64 luminance bins, about five times a second.
    var onHistogram: (([Float]) -> Void)?
    /// Every video frame, upright (on the video queue): the film viewfinder draws from it.
    var onFrame: ((CVPixelBuffer) -> Void)?
    /// The same samples as `onHistogram`, as 256 luma counts (on the video queue): the film viewfinder meters them.
    var onLevels: (([Int]) -> Void)?
    /// Every video sample (on the video queue) and, while the microphone is on, every audio one: the film video
    /// recorder takes them (视频模式, an experimental feature).
    var onVideoSample: ((CMSampleBuffer) -> Void)?
    var onAudioSample: ((CMSampleBuffer) -> Void)?
    /// The frames are in a log curve: the meter and the histogram read them as the ordinary video they stand for.
    private var logFrames = false
    private let audio = AVCaptureAudioDataOutput()
    private var micInput: AVCaptureDeviceInput?
    /// The size to shoot, in MP as named (12, 24, 48); 0 or a size the lens lacks takes its largest.
    var preferredMP = 0

    private(set) var lenses: [Lens] = []
    private(set) var frontLens: Lens?

    /// The lenses, named as Apple names them (13, 24, 100 mm on an iPhone 17 Pro). The field of
    /// view alone lands a few mm off (96 or 104 for the 100), so each is snapped to Apple's figure.
    static func lenses(position: AVCaptureDevice.Position) -> [Lens] {
        let types: [AVCaptureDevice.DeviceType] = [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera]
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: position).devices
        func halfFOV(_ d: AVCaptureDevice) -> Double { max(Double(d.activeFormat.videoFieldOfView) * .pi / 360, 0.01) }
        let wide = found.first { $0.deviceType == .builtInWideAngleCamera }
        // The main camera is 24 mm on the Pro phones with a 48 MP sensor (14 Pro on), 26 mm everywhere else — the
        // 48 MP main of the 15 / 16 / 17 / 16e / Air is 26 mm too, and none of them has a telephoto.
        // Any of its formats, not the active one: before the session is set up the active format is
        // a 16:9 video one with no 48 MP still (logged on an iPhone 17 Pro Max), which read as 26 mm.
        let hasTele = found.contains { $0.deviceType == .builtInTelephotoCamera }
        let wideMM = wide.map { w in
            hasTele && w.formats.contains { $0.supportedMaxPhotoDimensions.contains { megapixels($0) >= 40 } } ? 24.0 : 26.0
        } ?? 24
        return found.map { d -> Lens in
            switch d.deviceType {
            case .builtInUltraWideCamera:
                return Lens(device: d, millimetres: 13)
            case .builtInTelephotoCamera:
                // The telephoto against the main camera, then Apple's nearest figure.
                let estimate = wide.map { wideMM * tan(halfFOV($0)) / tan(halfFOV(d)) } ?? 18 / tan(halfFOV(d))
                let named = [48.0, 52, 65, 77, 100, 120].min { abs($0 - estimate) < abs($1 - estimate) } ?? estimate
                return Lens(device: d, millimetres: Int(named))
            default:
                return Lens(device: d, millimetres: position == .front ? Int((18 / tan(halfFOV(d))).rounded()) : Int(wideMM))
            }
        }
        .sorted { $0.millimetres < $1.millimetres }
    }

    // MARK: session

    /// One camera for the app's life: the session stays configured between visits, so reopening the camera only
    /// starts it running (configuring a 48 MP ProRAW pipeline from nothing is what made opening pause on black).
    static let shared = CameraController()

    /// Discover the lenses and configure the main camera ahead of the first visit, without starting it (nothing
    /// is captured and the camera light stays off). Only with access already granted.
    func prepare(format f: Format, mp: Int) {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        preferredMP = mp
        queue.async {
            self.format = f
            guard self.input == nil else { return }
            let t0 = CACurrentMediaTime()
            self.lenses = Self.lenses(position: .back)
            self.frontLens = Self.lenses(position: .front).first
            guard let main = self.lenses.first(where: { $0.device.deviceType == .builtInWideAngleCamera }) ?? self.lenses.first
            else { return }
            _ = self.configure(main.device)
            NSLog("SpektraLab capture: prepared in %.0f ms", (CACurrentMediaTime() - t0) * 1000)
        }
    }

    /// Ask for access, configure on `lens` (or the main camera), start. Returns an error text, or nil.
    func start() async -> String? {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .video) { break }
            fallthrough
        case .denied, .restricted: return String(localized: "没有相机权限，请在“设置 > Spektra Cam”里打开相机")
        default: break
        }
        await MainActor.run { ShotPlace.cameraUp = true }
        return await withCheckedContinuation { done in
            queue.async {
                if self.input == nil {
                    self.lenses = Self.lenses(position: .back)
                    self.frontLens = Self.lenses(position: .front).first
                    guard let main = self.lenses.first(where: { $0.device.deviceType == .builtInWideAngleCamera })
                            ?? self.lenses.first else {
                        done.resume(returning: String(localized: "找不到后置相机")); return
                    }
                    if let problem = self.configure(main.device) { done.resume(returning: problem); return }
                }
                self.levelFront()
                let t0 = CACurrentMediaTime()
                if !self.session.isRunning { self.session.startRunning() }
                NSLog("SpektraLab capture: running in %.0f ms", (CACurrentMediaTime() - t0) * 1000)
                done.resume(returning: nil)
            }
        }
    }

    func stop() {
        Task { @MainActor in ShotPlace.cameraUp = false }
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    /// The microphone into the session for 视频模式, and out again after: kept out while shooting stills so the app never
    /// holds the mic (the orange dot) for nothing. Asks for access the first time; without it the video is silent.
    func setMicrophone(_ on: Bool) async {
        #if DEBUG
        if DebugHooks.scratchLibrary != nil, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { return }     // no question left on the screen
        #endif
        if on, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        let allowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                self.session.beginConfiguration()
                defer { self.session.commitConfiguration(); done.resume() }
                if on, allowed, self.micInput == nil, let mic = AVCaptureDevice.default(for: .audio),
                   let input = try? AVCaptureDeviceInput(device: mic), self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.micInput = input
                    if !self.session.outputs.contains(self.audio), self.session.canAddOutput(self.audio) {
                        self.audio.setSampleBufferDelegate(self, queue: self.audioQueue)
                        self.session.addOutput(self.audio)
                    }
                } else if !on, let input = self.micInput {
                    self.session.removeInput(input)
                    self.micInput = nil
                }
            }
        }
    }
    private let audioQueue = DispatchQueue(label: "SpektraLab.camera.audio")

    /// `zoom` is the lens's digital zoom (1 = its own field of view), set once the lens is in.
    /// `ready` runs on the main queue once the lens is in (or at once when it has to wait for a shot to land).
    func use(_ device: AVCaptureDevice, zoom: Double = 1, ready: (@MainActor @Sendable () -> Void)? = nil) {
        queue.async {
            // Swapping the lens under a shot still being read out fails that shot: wait for it.
            if self.input?.device != device, !self.inFlight.isEmpty {
                self.waitingLens = (device, zoom)
                if let ready { DispatchQueue.main.async { ready() } }
                return
            }
            self.waitingLens = nil
            self.swap(to: device)
            self.levelFront()
            self.applyZoom(zoom)
            if let ready { DispatchQueue.main.async { ready() } }
        }
    }

    /// Another lens in: the settings made by hand go with it (`carryManual`); a focus point or an AE/AF lock does not,
    /// it was the old lens's (the page kept saying 锁定 while the new lens ran free).
    private func swap(to device: AVCaptureDevice) {
        guard let old = input?.device, old != device else { return }
        _ = configure(device)
        if old.position == device.position { carryManual(from: old, to: device) }
        aeafLocked = false
        backToAuto(keepingBias: true)
    }

    /// 定时拍摄: one blink of the flash's light, for whoever stands before the back camera and cannot see the numbers.
    func blinkLight() {
        queue.async {
            guard let d = self.input?.device, d.position == .back, d.hasTorch, d.isTorchAvailable, d.isTorchModeSupported(.on),
                  (try? d.lockForConfiguration()) != nil else { return }
            self.tappedAt = Date()          // the light's own change is no new subject: a focus point set for the shot stays
            d.torchMode = .on
            d.unlockForConfiguration()
            self.queue.asyncAfter(deadline: .now() + 0.12) {
                NSLog("SpektraLab camera: light %@", d.isTorchActive ? "blinked" : "did NOT come on")
                guard (try? d.lockForConfiguration()) != nil else { return }
                d.torchMode = .off
                d.unlockForConfiguration()
            }
        }
    }

    /// A new visit to the camera: no focus point or AE/AF lock left from the last one.
    func recentre() {
        queue.async { self.aeafLocked = false; self.backToAuto(keepingBias: true) }
    }

    /// Preview and viewfinder frames turn with the window, from Apple's rotation coordinator: upright on a phone (90°
    /// on the back camera), on its side on a wide window turned sideways (an iPhone Duo open, an iPad), so the
    /// viewfinder is as wide as the shot. The front camera's square sensor needs it too (faces lay on their side), and
    /// its shots take the coordinator's capture angle; the back camera's shots keep gravity's (`heldAngle`).
    private var frontRotation: AVCaptureDevice.RotationCoordinator?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationWatch: NSKeyValueObservation?

    private func levelFront() {
        guard let d = input?.device else { return }
        let layer = session.connections.compactMap(\.videoPreviewLayer).first
        if rotation?.device != d || (layer != nil && rotation?.previewLayer == nil) {
            let rc = AVCaptureDevice.RotationCoordinator(device: d, previewLayer: layer)
            rotation = rc
            rotationWatch = rc.observe(\.videoRotationAngleForHorizonLevelPreview) { [weak self] _, _ in
                self?.queue.async { self?.applyPreviewAngle() }
            }
        }
        frontRotation = d.position == .front ? rotation : nil
        applyPreviewAngle()
    }

    private func applyPreviewAngle() {
        guard let a = rotation?.videoRotationAngleForHorizonLevelPreview else { return }
        for c in session.connections where c.videoPreviewLayer != nil && c.isVideoRotationAngleSupported(a) { c.videoRotationAngle = a }
        if let c = video.connection(with: .video), c.isVideoRotationAngleSupported(a) { c.videoRotationAngle = a }
    }

    /// A lens asked for while a shot was in flight, put in when the last one lands.
    private var waitingLens: (AVCaptureDevice, Double)?

    /// A smooth zoom to `zoom` (the front camera's framings, as Camera glides between them).
    func rampZoom(_ zoom: Double, rate: Float = 3) {
        queue.async {
            // Not while another lens waits for a shot to land: that lens's zoom is set when it comes in.
            if self.waitingLens != nil { self.waitingLens?.1 = zoom; return }
            self.askedZoom = zoom
            guard self.format != .raw || !self.bayerSupported || self.videoSettings != nil,   // Bayer RAW refuses any zoom (see applyZoom)
                  let d = self.input?.device, (try? d.lockForConfiguration()) != nil else { return }
            let z = min(max(CGFloat(zoom), d.minAvailableVideoZoomFactor), d.maxAvailableVideoZoomFactor)
            d.ramp(toVideoZoomFactor: z, withRate: rate)   // rate = doublings a second: 3 → 1 → 1.59× in about 0.2 s
            d.unlockForConfiguration()
        }
    }

    /// The current lens's digital zoom, from the main actor (a pinch).
    func setZoom(_ zoom: Double) {
        queue.async {
            if self.waitingLens != nil { self.waitingLens?.1 = zoom } else { self.applyZoom(zoom) }
        }
    }

    /// Bayer RAW refuses any digital zoom (an ObjC exception), and setting 1× just before the shot
    /// caught the sensor still in its 2× read-out: the CFA shifted, the file came out purple. So under
    /// RAW the lens stays at 1×; the page enlarges its picture instead, and the zoom asked for (`askedZoom`)
    /// becomes the shot's crop.
    private var askedZoom = 1.0

    private func applyZoom(_ zoom: Double) {
        askedZoom = zoom
        let zoom = format == .raw && bayerSupported && videoSettings == nil ? 1 : zoom
        guard let d = input?.device, (try? d.lockForConfiguration()) != nil else { return }
        d.videoZoomFactor = min(max(CGFloat(zoom), d.minAvailableVideoZoomFactor), d.maxAvailableVideoZoomFactor)
        d.unlockForConfiguration()
    }

    private func configure(_ device: AVCaptureDevice) -> String? {
        guard let newInput = try? AVCaptureDeviceInput(device: device) else { return String(localized: "相机无法启动") }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if videoSettings != nil {      // back to neutral first: a photo format in the old lens's log curve was looked for, and none is a raise
            video.videoSettings = [:]
            session.automaticallyConfiguresCaptureDeviceForWideColor = true
        }
        session.sessionPreset = .photo
        if let input { session.removeInput(input) }
        guard session.canAddInput(newInput) else { return String(localized: "相机无法启动") }
        session.addInput(newInput)
        input = newInput
        if device.position == .front { useSquareSensor(device) }
        if !session.outputs.contains(output) {
            guard session.canAddOutput(output) else { return String(localized: "相机无法启动") }
            session.addOutput(output)
            output.maxPhotoQualityPrioritization = .quality
        }
        if !session.outputs.contains(video), session.canAddOutput(video) {
            video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            video.alwaysDiscardsLateVideoFrames = true
            video.setSampleBufferDelegate(self, queue: videoQueue)
            session.addOutput(video)
        }
        if let c = video.connection(with: .video), c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = device.position == .front
        }
        applySize()
        // The new lens's angle inside this configuration: set after the commit, the first frames came out turned
        // (a back → front → back flip showed the picture on its side for a moment).
        levelFront()
        NSLog("SpektraLab capture: lens %@ in-sensor zoom at %@", device.localizedName,
              device.activeFormat.secondaryNativeResolutionZoomFactors.map { String(format: "%.1fx", $0) }.joined(separator: ", "))
        // Bayer RAW formats are listed only while ProRAW is off: look, then set what the format wants.
        output.isAppleProRAWEnabled = false
        bayerSupported = output.availableRawPhotoPixelFormatTypes.contains { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
        output.isAppleProRAWEnabled = format == .proRAW && output.isAppleProRAWSupported
        quicken()
        if videoSettings != nil { applyVideo() }
        // An iPad with another window beside this one: the camera stops there unless asked for.
        if session.isMultitaskingCameraAccessSupported { session.isMultitaskingCameraAccessEnabled = true }
        return nil
    }

    /// The next shot may start while the last one is still being processed, and shows the moment of the press (iOS keeps
    /// the frames just gone by). Falls back to off with every lens and format that lacks it, so it is asked for after
    /// each change, inside the same configuration.
    private func quicken() {
        if output.isZeroShutterLagSupported { output.isZeroShutterLagEnabled = true }
        if output.isResponsiveCaptureSupported { output.isResponsiveCaptureEnabled = true }
        NSLog("SpektraLab capture: %@, no lag %d/%d, overlapping %d/%d, faster-for-less %d", format.rawValue,
              output.isZeroShutterLagEnabled ? 1 : 0, output.isZeroShutterLagSupported ? 1 : 0,
              output.isResponsiveCaptureEnabled ? 1 : 0, output.isResponsiveCaptureSupported ? 1 : 0,
              output.isFastCapturePrioritizationSupported ? 1 : 0)
    }

    /// The format shots will take; ProRAW and Bayer RAW cannot both be on.
    private(set) var format: Format = .proRAW
    private var bayerSupported = false

    func setFormat(_ f: Format) {
        queue.async {
            self.format = f
            guard self.input != nil, self.videoSettings == nil else { return }
            let wanted = f == .proRAW && self.output.isAppleProRAWSupported
            guard self.output.isAppleProRAWEnabled != wanted else { return }
            self.session.beginConfiguration()
            self.output.isAppleProRAWEnabled = wanted
            self.quicken()
            self.session.commitConfiguration()
        }
    }

    /// Megapixels as Apple names a size: 8064 × 6048 is "48 MP", not 49.
    static func megapixels(_ d: CMVideoDimensions) -> Int {
        // The front camera's square sensor (4896² / 4032²) shoots a 4:3 picture out of it: named by that (18 / 12 MP,
        // as Apple names them), so the size and ProRAW rules (12 or ≥ 40 MP) are the back camera's.
        let crop = d.width == d.height ? 0.75 : 1
        return Int((Double(d.width) * Double(d.height) * crop / 1_000_000).rounded(.down))
    }

    /// Portrait or landscape framing on the front camera (the phone held upright either way).
    private var frontLandscape = false

    func setFrontLandscape(_ on: Bool) {
        queue.async {
            self.frontLandscape = on
            if let d = self.input?.device, d.position == .front { self.applyFraming(d) }
        }
    }

    /// The front camera as the Camera app uses it: the square sensor's full format (a 16:9 one was what `.photo`
    /// gave: no framing turn, smaller files), framed 4:3 portrait or landscape.
    private func useSquareSensor(_ d: AVCaptureDevice) {
        guard #available(iOS 26.0, *) else { return }
        func area(_ f: AVCaptureDevice.Format) -> Int {
            f.supportedMaxPhotoDimensions.map { Int($0.width) * Int($0.height) }.max() ?? 0
        }
        let square = d.formats.filter { $0.isSmartFramingSupported && $0.supportedDynamicAspectRatios.count > 1 }
        guard let f = square.max(by: { area($0) < area($1) }), (try? d.lockForConfiguration()) != nil else { return }
        d.activeFormat = f
        d.unlockForConfiguration()
        applyFraming(d)
    }

    private func applyFraming(_ d: AVCaptureDevice) {
        guard #available(iOS 26.0, *) else { return }
        // Measured on the 17 Pro Max (2026-11-17), at the rotation coordinator's angle (0°: this sensor is mounted
        // upright): 4:3 gives 3024×4032 frames (portrait), 3:4 gives 4032×3024 (landscape).
        let want = frontLandscape ? "3x4" : "4x3"
        guard let r = d.activeFormat.supportedDynamicAspectRatios.first(where: { $0.rawValue.hasSuffix(want) }),
              (try? d.lockForConfiguration()) != nil else { return }
        d.setDynamicAspectRatio(r) { [weak self] _, _ in self?.queue.async { self?.levelFront() } }
        d.unlockForConfiguration()
        let framings = d.smartFramingMonitor?.supportedFramings.map { "\($0.aspectRatio.rawValue)@\($0.zoomFactor)" } ?? []
        NSLog("SpektraLab capture: front %@ framing, ProRAW %d, framings %@", want, output.isAppleProRAWSupported ? 1 : 0,
              framings.joined(separator: " "))
    }

    private func applySize() {
        guard let device = input?.device else { return }
        let sizes = device.activeFormat.supportedMaxPhotoDimensions
            .sorted { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }
        if let pick = sizes.last(where: { Self.megapixels($0) == preferredMP }) ?? sizes.last {
            output.maxPhotoDimensions = pick
        }
    }

    func setSize(_ mp: Int) {
        queue.async { self.preferredMP = mp; self.applySize() }
    }

    /// Format and size together, in one configuration: each of them rebuilds the photo pipeline
    /// on its own (ProRAW on/off most of all), and two rebuilds in a row made the switch stall.
    func setMode(_ f: Format, mp: Int) {
        queue.async {
            let t0 = CACurrentMediaTime()
            self.format = f
            self.preferredMP = mp
            // In 视频 the photo pipeline waits: the format and size are put back when the mode ends (`applyVideo`).
            guard let device = self.input?.device, self.videoSettings == nil else { return }
            let wanted = f == .proRAW && self.output.isAppleProRAWSupported
            self.session.beginConfiguration()
            if self.output.isAppleProRAWEnabled != wanted { self.output.isAppleProRAWEnabled = wanted }
            self.applySize()
            self.quicken()
            self.session.commitConfiguration()
            // RAW holds the lens at 1× (`applyZoom`); leaving it, the zoom comes back from the page.
            if f == .raw, self.bayerSupported, device.videoZoomFactor != 1 { self.applyZoom(1) }
            NSLog("SpektraLab capture: mode %@ %d MP in %.0f ms", f.rawValue, mp, (CACurrentMediaTime() - t0) * 1000)
        }
    }

    // MARK: video (实验性功能)

    /// 视频模式's settings; nil = photos. On the camera queue.
    private var videoSettings: VideoSettings?

    private var offers: [String: VideoSettings.Offer] = [:]
    /// Asked four times a second, and it goes through every format of the lens.
    private func offer(_ d: AVCaptureDevice) -> VideoSettings.Offer {
        let v = videoSettings ?? VideoSettings(), key = "\(d.uniqueID)|\(v.label)"
        if let known = offers[key] { return known }
        let made = VideoSettings.offer(on: d, size: v.size, fps: v.fps)
        offers[key] = made
        return made
    }

    /// Into 视频 with these settings (again with new ones), or back to photos with nil.
    func setVideo(_ v: VideoSettings?) {
        queue.async {
            guard v != self.videoSettings else { return }
            self.videoSettings = v
            self.applyVideo()
        }
    }

    /// The lens's format for the video size and rate (or the photo preset back), its stabilisation, and the zoom asked
    /// for (a new format starts at 1×).
    private func applyVideo() {
        guard let d = input?.device else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        let connection = video.connection(with: .video)
        video.videoSettings = [:]      // the lens's own while it changes over (`setPixels`)
        if let v = videoSettings {
            // The rate asked for, else 30, else 1080p at 30; in ordinary colour where the lens lacks the one asked for.
            func find(_ size: VideoSettings.Size, _ fps: Int, _ space: VideoSettings.Space) -> (AVCaptureDevice.Format, Int, VideoSettings.Space)? {
                VideoSettings.format(on: d, size: size, fps: fps, space: space, proRes: v.file.codec.isProRes && v.take != .live).map { ($0, fps, space) }
            }
            let f = find(v.size, v.fps, v.captured) ?? find(v.size, 30, v.captured) ?? find(v.size, v.fps, .rec709) ?? find(v.size, 30, .rec709) ?? find(.hd, 30, .rec709)
            guard let (format, fps, space) = f else { NSLog("SpektraLab video: no format for %@", v.label); return }
            if output.isAppleProRAWEnabled { output.isAppleProRAWEnabled = false }
            guard (try? d.lockForConfiguration()) != nil else { return }
            session.automaticallyConfiguresCaptureDeviceForWideColor = false
            d.activeFormat = format
            if let colour = space.capture { d.activeColorSpace = colour }
            let frame = CMTime(value: 1, timescale: CMTimeScale(fps))
            d.activeVideoMinFrameDuration = frame
            d.activeVideoMaxFrameDuration = frame
            d.unlockForConfiguration()
            if let largest = format.supportedMaxPhotoDimensions.last { output.maxPhotoDimensions = largest }
            setPixels()
            logFrames = space.isLog
            if let c = connection, c.isVideoStabilizationSupported { c.preferredVideoStabilizationMode = v.stabilization.mode }
            NSLog("SpektraLab video: %@ at %d fps, %@ into %@ %@, stabilisation %@, frames %@", v.size.title, fps, space.rawValue, v.file.codec.rawValue,
                  v.file.space.rawValue, v.stabilization.rawValue, "\(video.videoSettings ?? [:])")
        } else {
            logFrames = false
            session.automaticallyConfiguresCaptureDeviceForWideColor = true
            if let c = connection, c.isVideoStabilizationSupported { c.preferredVideoStabilizationMode = .off }
            session.sessionPreset = .photo
            if d.position == .front { useSquareSensor(d) }
            setPixels()
            applySize()
            output.isAppleProRAWEnabled = format == .proRAW && output.isAppleProRAWSupported
            quicken()
        }
        levelFront()
        applyZoom(askedZoom)
    }

    /// The frames' pixel format, once the lens has its new one: the first of those wanted that it offers, else its own. One it
    /// does not offer raises: leaving 视频 crashed, asking for BGRA while the lens was still in Apple Log.
    private func setPixels() {
        var wanted = [kCVPixelFormatType_32BGRA]
        // The film's colours at once are drawn from BGRA; everything else is written as the camera hands it over.
        if let v = videoSettings, v.take != .live {
            wanted.insert(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, at: 0)
            if v.captured.tenBit || v.file.codec.isProRes { wanted.insert(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, at: 0) }
            if v.file.codec.isProRes { wanted.insert(kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, at: 0) }
        }
        let has = video.availableVideoPixelFormatTypes
        video.videoSettings = wanted.first(where: has.contains).map { [kCVPixelBufferPixelFormatTypeKey as String: $0] } ?? [:]
    }

    #if DEBUG
    static func four(_ t: FourCharCode) -> String { String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: t >> $0) }, encoding: .ascii) ?? "\(t)" }
    var debugVideo: String {
        guard let d = input?.device else { return "no camera" }
        let four = Self.four
        return "\(d.activeFormat), colour \(d.activeColorSpace.rawValue), frames \(((video.videoSettings?[kCVPixelBufferPixelFormatTypeKey as String]) as? FourCharCode).map(four) ?? "-") of \(video.availableVideoPixelFormatTypes.map(four)), ProRAW \(output.isAppleProRAWEnabled), photo \(output.maxPhotoDimensions), preset \(session.sessionPreset.rawValue), mic \(micInput != nil), offer \(d.formats.count)"
    }
    #endif

    /// How far a recording must turn (degrees, clockwise) to stand as the phone is held: its frames come at the
    /// preview's angle (upright on a phone), the shot's angle is gravity's (the front camera: the coordinator's).
    func recordingTurn() async -> CGFloat {
        await withCheckedContinuation { done in
            queue.async {
                let preview = self.video.connection(with: .video)?.videoRotationAngle ?? 90
                guard let d = self.input?.device else { done.resume(returning: 0); return }
                if d.position == .front {
                    // Mirrored frames turn the other way.
                    let capture = self.frontRotation?.videoRotationAngleForHorizonLevelCapture ?? preview
                    done.resume(returning: preview - capture)
                } else {
                    done.resume(returning: Self.heldAngle - preview)
                }
            }
        }
    }

    // MARK: exposure, white balance, focus

    private func adjust(_ body: @escaping (AVCaptureDevice) -> Void) {
        queue.async {
            guard let d = self.input?.device, (try? d.lockForConfiguration()) != nil else { return }
            body(d)
            d.unlockForConfiguration()
        }
    }

    func setBias(_ ev: Float) {
        adjust { d in d.setExposureTargetBias(min(max(ev, d.minExposureTargetBias), d.maxExposureTargetBias)) }
    }

    /// Manual shutter and ISO; nil for either keeps the current value. `auto` goes back to the meter.
    func setManual(shutter: Double?, iso: Float?) {
        adjust { d in
            // Throws an ObjC exception (a crash, 2026-12-12) on a camera without custom exposure.
            guard d.isExposureModeSupported(.custom) else { return }
            let f = d.activeFormat
            // In 视频 no longer than a frame: a longer exposure would slow the frame rate down.
            let longest = self.videoSettings.map { min(f.maxExposureDuration.seconds, 1 / Double($0.fps)) } ?? f.maxExposureDuration.seconds
            let s = shutter.map { min(max($0, f.minExposureDuration.seconds), longest) }
            let i = iso.map { min(max($0, f.minISO), f.maxISO) }
            d.setExposureModeCustom(duration: s.map { CMTime(seconds: $0, preferredTimescale: 1_000_000) }
                                        ?? AVCaptureDevice.currentExposureDuration,
                                    iso: i ?? AVCaptureDevice.currentISO)
        }
    }

    func setAutoExposure() {
        adjust { d in if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure } }
    }

    /// A lens change: the new lens takes the settings made by hand — shutter, ISO, white balance, exposure bias (it came
    /// in automatic, and the page still showed the old values — zooming across lenses with the card open went wrong).
    private func carryManual(from old: AVCaptureDevice, to new: AVCaptureDevice) {
        guard (try? new.lockForConfiguration()) != nil else { return }
        defer { new.unlockForConfiguration() }
        if old.exposureMode == .custom, new.isExposureModeSupported(.custom) {
            let f = new.activeFormat
            let t = min(max(old.exposureDuration.seconds, f.minExposureDuration.seconds), f.maxExposureDuration.seconds)
            new.setExposureModeCustom(duration: CMTime(seconds: t, preferredTimescale: 1_000_000),
                                      iso: min(max(old.iso, f.minISO), f.maxISO))
        }
        if old.whiteBalanceMode == .locked, old.isLockingWhiteBalanceWithCustomDeviceGainsSupported,
           new.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            // Gains outside 1…max throw (an ObjC exception): clamp both ways.
            var g = old.deviceWhiteBalanceGains
            let m = old.maxWhiteBalanceGain
            g.redGain = min(max(g.redGain, 1), m); g.greenGain = min(max(g.greenGain, 1), m); g.blueGain = min(max(g.blueGain, 1), m)
            var n = new.deviceWhiteBalanceGains(for: old.temperatureAndTintValues(for: g))
            let nm = new.maxWhiteBalanceGain
            n.redGain = min(max(n.redGain, 1), nm); n.greenGain = min(max(n.greenGain, 1), nm); n.blueGain = min(max(n.blueGain, 1), nm)
            new.setWhiteBalanceModeLocked(with: n)
        }
        new.setExposureTargetBias(min(max(old.exposureTargetBias, new.minExposureTargetBias), new.maxExposureTargetBias))
    }

    func setTemperature(_ kelvin: Float?) {
        adjust { d in
            guard let kelvin else {
                if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
                return
            }
            guard d.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { return }
            var g = d.deviceWhiteBalanceGains(for: AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: kelvin, tint: 0))
            let m = d.maxWhiteBalanceGain
            g.redGain = min(max(g.redGain, 1), m); g.greenGain = min(max(g.greenGain, 1), m); g.blueGain = min(max(g.blueGain, 1), m)
            d.setWhiteBalanceModeLocked(with: g)
        }
    }

    /// Set once a tap or a hold moves focus off the centre; the scene's next big change takes it back
    /// (`subjectAreaDidChange`), as Camera does. A hold (AE/AF lock) is never taken back.
    private var subjectObserver: NSObjectProtocol?
    private var aeafLocked = false
    /// When the last tap focused: the lens's own travel can read as a "subject change", which pulled focus back to
    /// the centre right after the tap (a second, jerky focus). Changes this soon after a tap are ignored.
    private var tappedAt = Date.distantPast

    private func watchSubject(_ d: AVCaptureDevice) {
        d.isSubjectAreaChangeMonitoringEnabled = true
        guard subjectObserver == nil else { return }
        subjectObserver = NotificationCenter.default.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification,
                                                                 object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                guard Date().timeIntervalSince(self.tappedAt) > 2 else { return }
                self.backToAuto()
            }
        }
    }

    /// Focus and meter on the centre again, continuously, with no exposure bias (or the one there is).
    private func backToAuto(keepingBias: Bool = false) {
        adjust { d in
            guard !self.aeafLocked else { return }
            let centre = CGPoint(x: 0.5, y: 0.5)
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = centre }
            if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = centre }
            if d.exposureMode != .custom, d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            if !keepingBias { d.setExposureTargetBias(0) }
            d.isSubjectAreaChangeMonitoringEnabled = false
        }
    }

    /// Focus and meter at a point in device coordinates (0…1, the sensor's landscape frame). As in Camera, a new
    /// point starts at no exposure bias, and a big change in the scene later returns to the centre.
    func focus(at point: CGPoint) {
        adjust { d in
            self.aeafLocked = false
            d.setExposureTargetBias(0)
            self.watchSubject(d)
            // One focus at the point (`.autoFocus`), as Camera and Apple's AVCam do: re-setting continuous autofocus
            // with a new point did not move the lens — only the exposure followed the tap. The subject-area change
            // (`watchSubject`) hands focus back to the continuous centre later.
            self.tappedAt = Date()
            // A slower, steadier pull to the new distance, as Camera's (meant for video; on stills it only eases the move).
            if d.isSmoothAutoFocusSupported { d.isSmoothAutoFocusEnabled = true }
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = point }
            if d.isFocusModeSupported(.autoFocus) { d.focusMode = .autoFocus }
            else if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = point }
            if d.exposureMode != .custom, d.isExposureModeSupported(.continuousAutoExposure) {
                d.exposureMode = .continuousAutoExposure
            }
            NSLog("SpektraLab camera: focus at %.2f,%.2f (focus point %@, mode %d)", point.x, point.y,
                  d.isFocusPointOfInterestSupported ? "yes" : "NO", d.focusMode.rawValue)
        }
    }

    /// AE/AF lock, as Camera's long press: focus and meter once at the point, then hold both (a tap unlocks:
    /// `focus(at:)` goes back to continuous).
    func lock(at point: CGPoint) {
        adjust { d in
            self.aeafLocked = true
            d.isSubjectAreaChangeMonitoringEnabled = false
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = point }
            if d.isFocusModeSupported(.autoFocus) { d.focusMode = .autoFocus }        // one focus, then held
            if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = point }
            if d.exposureMode != .custom, d.isExposureModeSupported(.autoExpose) { d.exposureMode = .autoExpose }
        }
    }

    /// 一卷: the light and the distance as the phone's own meter and autofocus have them; nil while the camera is not running.
    func meter() async -> RollMeter? {
        await withCheckedContinuation { done in
            queue.async {
                guard self.session.isRunning, let d = self.input?.device, d.iso > 0, d.exposureDuration.seconds > 0 else { done.resume(returning: nil); return }
                let f = d.activeFormat
                var m = RollMeter()
                m.light = d.exposureDuration.seconds * Double(d.iso) / exp2(Double(d.exposureTargetOffset))
                m.aperture = Double(d.lensAperture)
                m.lens = Double(d.lensPosition)
                if d.minimumFocusDistance > 0 { m.nearest = Double(d.minimumFocusDistance) / 1000 }
                m.seconds = f.minExposureDuration.seconds...max(f.maxExposureDuration.seconds, f.minExposureDuration.seconds)
                m.iso = Double(f.minISO)...Double(max(f.maxISO, f.minISO))
                done.resume(returning: m)
            }
        }
    }

    /// The lens held at a place of its own (0 nearest … 1), back once it is there; `recentre()` hands it back to the autofocus.
    /// iOS's own word that it is there came up to 2.4 s late (17 Pro Max): the lens is watched instead, for 0.35 s at most.
    func hold(lens at: Double) async {
        let at = Float(min(max(at, 0), 1)), from = CACurrentMediaTime()
        queue.async {
            // Asked for on a lens that cannot, iOS throws an ObjC exception.
            guard self.session.isRunning, let d = self.input?.device, d.isLockingFocusWithCustomLensPositionSupported, (try? d.lockForConfiguration()) != nil else { return }
            d.setFocusModeLocked(lensPosition: at, completionHandler: nil)
            d.unlockForConfiguration()
        }
        var now: Float = -1
        while abs(now - at) > 0.01, CACurrentMediaTime() - from < 0.35 {
            try? await Task.sleep(for: .milliseconds(12))
            now = await withCheckedContinuation { done in queue.async { done.resume(returning: self.input?.device.lensPosition ?? at) } }
        }
        NSLog("SpektraLab capture: lens at %.3f of %.3f after %.0f ms", now, at, (CACurrentMediaTime() - from) * 1000)
    }

    /// The current state, for the page's readouts and controls.
    func status() async -> Status {
        await withCheckedContinuation { done in
            queue.async {
                var s = Status()
                if let d = self.input?.device {
                    let f = d.activeFormat
                    s.shutter = d.exposureDuration.seconds
                    s.iso = d.iso
                    s.bias = d.exposureTargetBias
                    s.manual = d.exposureMode == .custom
                    s.minISO = f.minISO; s.maxISO = f.maxISO
                    s.minShutter = f.minExposureDuration.seconds
                    s.maxShutter = min(f.maxExposureDuration.seconds, 1.0 / 3)
                    s.minBias = d.minExposureTargetBias; s.maxBias = d.maxExposureTargetBias
                    s.wbLocked = d.whiteBalanceMode == .locked
                    // The conversion throws (an ObjC exception, a crash) for gains outside 1…max, which a
                    // camera reports while it settles or on a lens that cannot lock custom gains.
                    if d.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
                        var g = d.deviceWhiteBalanceGains
                        let m = d.maxWhiteBalanceGain
                        g.redGain = min(max(g.redGain, 1), m); g.greenGain = min(max(g.greenGain, 1), m)
                        g.blueGain = min(max(g.blueGain, 1), m)
                        s.temperature = d.temperatureAndTintValues(for: g).temperature
                    }
                    #if DEBUG
                    if DebugHooks.finder != nil { s.shutter = 1.0 / 250; s.iso = 64 }
                    #endif
                    s.flash = d.hasFlash
                    s.megapixels = Self.megapixels(self.output.maxPhotoDimensions)
                    s.sizes = Array(Set(f.supportedMaxPhotoDimensions.map(Self.megapixels).filter { $0 >= 5 })).sorted()
                }
                s.proRAW = self.output.isAppleProRAWSupported
                if #available(iOS 26.0, *), let d = self.input?.device, d.position == .front {
                    s.turnsFraming = d.activeFormat.supportedDynamicAspectRatios.count > 1
                    let want = self.frontLandscape ? "3x4" : "4x3"
                    s.frontZooms = Array(Set((d.smartFramingMonitor?.supportedFramings ?? [])
                        .filter { $0.aspectRatio.rawValue.hasSuffix(want) }.map { Double($0.zoomFactor) })).sorted()
                }
                s.bayer = self.bayerSupported
                if let d = self.input?.device {
                    s.video = self.offer(d)
                }
                #if DEBUG
                if DebugHooks.finder != nil {
                    s.video = VideoSettings.Offer(rates4K: VideoSettings.rates, rates1080: VideoSettings.rates, spaces: VideoSettings.Space.allCases, proRes: true)
                }
                #endif
                if let a = self.rotation?.videoRotationAngleForHorizonLevelPreview { s.framesLandscape = Int(a.rounded()) % 180 == 0 }
                done.resume(returning: s)
            }
        }
    }

    // MARK: capture

    /// One exposure. The file is ProRAW DNG, Bayer RAW DNG or HEIF, exactly as the camera wrote it.
    /// `exposure`: with this shutter time and ISO, whatever the viewfinder runs at (`.raw` only, else a HEIF of one frame), and
    /// without iOS's own shutter sound where it allows that: 一卷 has the film camera's.
    func capture(_ format: Format, flash: Flash, exposure: (seconds: Double, iso: Double)? = nil) async throws -> Shot {
        let pressed = CACurrentMediaTime()
        return try await withCheckedThrowingContinuation { (done: CheckedContinuation<Shot, Error>) in
            queue.async {
                // No live video connection (the session interrupted or stopped): capturePhoto would raise an ObjC
                // exception, which ends the app.
                guard self.session.isRunning, let live = self.output.connection(with: .video), live.isActive, live.isEnabled else {
                    done.resume(throwing: DecodeError.unreadable(String(localized: "相机没有准备好，请再按一次")))
                    return
                }
                var rawSettings: AVCapturePhotoSettings?
                var raw = false
                // A bracket of one: the viewfinder keeps its own exposure, and the shot does not wait for it to change.
                var one: AVCaptureBracketedStillImageSettings?
                if let exposure, self.output.maxBracketedCapturePhotoCount >= 1, let f = self.input?.device.activeFormat {
                    let time = CMTimeMinimum(CMTimeMaximum(CMTime(seconds: exposure.seconds, preferredTimescale: 1_000_000), f.minExposureDuration), f.maxExposureDuration)
                    one = AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(exposureDuration: time, iso: min(max(Float(exposure.iso), f.minISO), f.maxISO))
                }
                let types = self.output.availableRawPhotoPixelFormatTypes
                if format == .proRAW, self.output.isAppleProRAWEnabled,
                   let type = types.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) {
                    rawSettings = AVCapturePhotoSettings(rawPixelFormatType: type)
                    raw = true
                } else if format == .raw, !self.output.isAppleProRAWEnabled,
                          let type = types.first(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }) {
                    // One sensor frame has no highlight room of its own (ProRAW's fusion has): taken 1 EV under the
                    // meter, a one-frame bracket so the viewfinder keeps its brightness. The film's own meter
                    // (auto exposure) brings the picture back up. Not with flash: a bracket takes none. Nor with a shutter
                    // or ISO set by hand: the shot is taken with those.
                    if let one {
                        rawSettings = AVCapturePhotoBracketSettings(rawPixelFormatType: type, processedFormat: nil, bracketedSettings: [one])
                    } else if flash == .off, self.output.maxBracketedCapturePhotoCount >= 1,
                       let d = self.input?.device, d.exposureMode != .custom {
                        let bias = max(d.exposureTargetBias - 1, d.minExposureTargetBias)
                        rawSettings = AVCapturePhotoBracketSettings(
                            rawPixelFormatType: type, processedFormat: nil,
                            bracketedSettings: [AVCaptureAutoExposureBracketedStillImageSettings
                                .autoExposureSettings(exposureTargetBias: bias)])
                    } else {
                        rawSettings = AVCapturePhotoSettings(rawPixelFormatType: type)
                    }
                    raw = true
                }
                if !raw, let one, self.output.availablePhotoCodecTypes.contains(.hevc) {
                    rawSettings = AVCapturePhotoBracketSettings(rawPixelFormatType: 0, processedFormat: [AVVideoCodecKey: AVVideoCodecType.hevc], bracketedSettings: [one])
                }
                let settings = rawSettings ?? (self.output.availablePhotoCodecTypes.contains(.hevc)
                    ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                    : AVCapturePhotoSettings())
                if format == .raw && raw {
                    // One frame off the sensor: its own (binned) size, and no multi-frame pipeline.
                    if let twelve = self.input?.device.activeFormat.supportedMaxPhotoDimensions
                        .first(where: { Self.megapixels($0) >= 11 }) { settings.maxPhotoDimensions = twelve }
                    settings.photoQualityPrioritization = .speed
                } else {
                    settings.maxPhotoDimensions = self.output.maxPhotoDimensions
                    settings.photoQualityPrioritization = one == nil ? .quality : .speed
                }
                if #available(iOS 18.0, *), exposure != nil, self.output.isShutterSoundSuppressionSupported { settings.isShutterSoundSuppressionEnabled = true }
                let mode: AVCaptureDevice.FlashMode = flash == .on ? .on : flash == .auto ? .auto : .off
                if self.output.supportedFlashModes.contains(mode) { settings.flashMode = mode }
                if let connection = self.output.connection(with: .video) {
                    let front = self.input?.device.position == .front
                    let angle = front ? self.frontRotation?.videoRotationAngleForHorizonLevelCapture ?? Self.heldAngle : Self.heldAngle
                    if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }      // raises on any other
                    // A selfie as it was seen in the viewfinder (the Camera app's default, 镜像前置镜头).
                    if connection.isVideoMirroringSupported {
                        connection.automaticallyAdjustsVideoMirroring = false
                        connection.isVideoMirrored = front
                    }
                }
                if let place = ShotPlace.gps { settings.metadata[kCGImagePropertyGPSDictionary as String] = place }
                let id = settings.uniqueID
                let zoom = raw && self.format == .raw && self.bayerSupported
                    ? self.askedZoom : Double(self.input?.device.videoZoomFactor ?? 1)
                let asked = Int(max(settings.maxPhotoDimensions.width, settings.maxPhotoDimensions.height))
                // Measured on the 17 Pro Max: a HEIF from a back lens lets the next one be exposed while it is processed; a
                // ProRAW and the front camera hold it back until the file is out (half a second late and more), though iOS
                // says it is ready.
                let overlaps = !raw && self.output.isResponsiveCaptureEnabled && self.input?.device.position == .back
                let delegate = PhotoDelegate(isRAW: raw, zoom: zoom, asked: asked, pressed: pressed, overlaps: overlaps, free: { [weak self] in
                    DispatchQueue.main.async { self?.gate.free() }
                }) { [weak self] result in
                    self?.queue.async {
                        guard let self else { return }
                        self.inFlight[id] = nil
                        if self.inFlight.isEmpty, let (d, z) = self.waitingLens {
                            self.waitingLens = nil
                            self.swap(to: d)
                            self.applyZoom(z)
                        }
                    }
                    done.resume(with: result)
                }
                self.inFlight[id] = delegate
                self.output.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }

    /// The photo's rotation from how the phone is held (portrait 90°, landscape 0° / 180°).
    nonisolated(unsafe) static var heldAngle: CGFloat = 90
}

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audio { onAudioSample?(sampleBuffer); return }
        onVideoSample?(sampleBuffer)
        var image = CMSampleBufferGetImageBuffer(sampleBuffer)
        #if DEBUG
        image = DebugHooks.finder ?? image
        #endif
        if let onFrame, let image { onFrame(image) }
        frameCount += 1
        guard frameCount % 6 == 0, onHistogram != nil || onLevels != nil, let buffer = image else { return }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let kind = CVPixelBufferGetPixelFormatType(buffer), planar = CVPixelBufferIsPlanar(buffer)
        let deep = [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange].contains(kind)
        // Another one passes by while the camera changes over.
        guard deep || [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange].contains(kind) else { return }
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer) else { return }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let row = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
        let p = base.assumingMemoryBound(to: UInt8.self), log = logFrames
        var bins = [Float](repeating: 0, count: 64)
        var levels = [Int](repeating: 0, count: 256)
        let step = max(1, Int((Double(w * h) / 20_000).squareRoot()))
        var y = 0
        while y < h {
            var x = 0
            while x < w {
                let l: Int
                if deep {                       // luma, 10 bits at the top of 16
                    let code = (Int(p[y * row + x * 2]) | Int(p[y * row + x * 2 + 1]) << 8) >> 6
                    l = log ? Int(AppleLog.videoLevel[code]) : max(0, (code - 64) * 255 / 876)
                } else if planar {
                    l = max(0, (Int(p[y * row + x]) - 16) * 255 / 219)
                } else {
                    let o = y * row + x * 4   // BGRA
                    l = (Int(p[o + 2]) * 54 + Int(p[o + 1]) * 183 + Int(p[o]) * 19) >> 8
                }
                bins[min(63, l >> 2)] += 1
                levels[min(255, l)] += 1
                x += step
            }
            y += step
        }
        let top = max(bins.max() ?? 1, 1)
        onHistogram?(bins.map { $0 / top })
        onLevels?(levels)
    }
}

/// Says whether the camera can expose at this moment. A press while it is still busy with the last shot is not taken:
/// iOS would queue it and expose later, with whatever is in front of the lens by then.
@MainActor @Observable
final class ShutterGate: NSObject, AVCapturePhotoOutputReadinessCoordinatorDelegate {
    /// The last shot still has the camera, or iOS is behind with its processing.
    var busy: Bool { taken != nil || behind }
    private var behind = false
    /// The shot that has the camera (`PhotoDelegate.free`).
    private var taken: Int64?
    @ObservationIgnored private let coordinator: AVCapturePhotoOutputReadinessCoordinator

    init(_ output: AVCapturePhotoOutput) {
        coordinator = AVCapturePhotoOutputReadinessCoordinator(photoOutput: output)
        super.init()
        coordinator.delegate = self
    }

    /// Takes the shutter for one shot; nil = not now. Shut from this call on, so a second tap waiting behind this one is
    /// refused too. A shot that fails gives it back (`release`).
    func take() -> Int64? {
        guard taken == nil else { return nil }
        let settings = AVCapturePhotoSettings()
        switch coordinator.captureReadiness {
        case .ready: coordinator.startTrackingCaptureRequest(using: settings)   // until the shot's own settings (newer) are in
        case .sessionNotRunning: break          // `capture` refuses it with a message
        default: return nil
        }
        taken = settings.uniqueID
        return settings.uniqueID
    }

    func free() { taken = nil }

    func release(_ ticket: Int64) {
        if taken == ticket { taken = nil }
        coordinator.stopTrackingCaptureRequest(using: ticket)
    }

    nonisolated func readinessCoordinator(_ coordinator: AVCapturePhotoOutputReadinessCoordinator,
                                          captureReadinessDidChange captureReadiness: AVCapturePhotoOutput.CaptureReadiness) {
        MainActor.assumeIsolated {              // always called on the main queue
            behind = captureReadiness == .notReadyWaitingForCapture || captureReadiness == .notReadyWaitingForProcessing
        }
    }
}

private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let isRAW: Bool
    let zoom: Double
    let asked: Int
    let pressed: CFTimeInterval
    /// The next one can be exposed (`free`) as soon as this one is, not only once its file is out.
    let overlaps: Bool
    let free: () -> Void
    let finish: (Result<CameraController.Shot, Error>) -> Void
    private var data: Data?

    init(isRAW: Bool, zoom: Double, asked: Int, pressed: CFTimeInterval, overlaps: Bool, free: @escaping () -> Void,
         finish: @escaping (Result<CameraController.Shot, Error>) -> Void) {
        self.isRAW = isRAW
        self.zoom = zoom
        self.asked = asked
        self.pressed = pressed
        self.overlaps = overlaps
        self.free = free
        self.finish = finish
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        if overlaps, !resolvedSettings.isFlashEnabled { free() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if !overlaps || photo.resolvedSettings.isFlashEnabled { free() }     // under flash the next one failed (−12780)
        if error == nil, !isRAW || photo.isRawPhoto { data = photo.fileDataRepresentation() }
        NSLog("SpektraLab capture: exposed %.0f ms from the press, here after %.0f ms%@", (photo.timestamp.seconds - pressed) * 1000,
              (CACurrentMediaTime() - pressed) * 1000, photo.resolvedSettings.isFlashEnabled ? ", flash" : "")
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if let data {
            finish(.success(CameraController.Shot(data: data, isRAW: isRAW, zoom: zoom, askedLongEdge: asked)))
        } else {
            finish(.failure(error ?? DecodeError.unreadable(String(localized: "相机没有返回照片"))))
        }
    }
}

/// The phone's roll, for the level and for which way up a photo is written.
@MainActor
final class LevelMeter: ObservableObject {
    /// Degrees the horizon is tilted, −180…180 (0 = level in portrait); nil while the phone lies nearly flat, where
    /// gravity says nothing of it.
    @Published private(set) var roll: Double? = 0
    /// How far the camera's controls turn so they read upright, degrees (0, 90, -90): changes only when the phone
    /// is turned past 45° to a landscape side (upside down keeps portrait, as the Camera app does).
    @Published private(set) var uiTurn: Double = 0
    private let motion = CMMotionManager()

    func start() {
        #if DEBUG
        if let g = DebugHooks.tilt, g.count == 2 { return follow(x: g[0], y: g[1]) }
        if DebugHooks.finder != nil { return }
        #endif
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let g = m?.gravity else { return }
            let (x, y) = (g.x, g.y)
            MainActor.assumeIsolated { self?.follow(x: x, y: y) }
        }
    }

    /// Gravity along the screen's right and up, in g.
    private func follow(x: Double, y: Double) {
        // Under ~20° from lying flat (a table or a dish from above): which way up is left as it was, or noise decides it.
        guard hypot(x, y) > 0.35 else {
            if roll != nil { roll = nil }
            return
        }
        let angle = atan2(x, -y) * 180 / .pi
        // Where the interface itself turns (an iPad, the Duo open), it is already upright: the controls stay
        // put and the level reads against the nearest side (they lay sideways, 2026-12-08).
        let turns = AppDelegate.turns(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        roll = turns ? angle - (angle / 90).rounded() * 90 : angle
        let turn: Double = turns || abs(angle) < 45 || abs(angle) > 135 ? 0 : (angle > 0 ? -90 : 90)
        if uiTurn != turn { uiTurn = turn }
        // Which way up the photo is: portrait 90°, landscape left 0°, right 180°, upside down 270°.
        CameraController.heldAngle = abs(angle) < 45 ? 90 : abs(angle) > 135 ? 270 : angle > 0 ? 180 : 0
    }

    func stop() { motion.stopDeviceMotionUpdates() }
}

/// One way to shoot: a format at a size, with what it costs. ProRAW comes at 12 and 48 MP only.
struct CaptureMode: Identifiable, Hashable {
    let format: CameraController.Format
    let megapixels: Int
    var id: String { "\(format.rawValue)-\(megapixels)" }
    var title: String { "\(format.title) · \(megapixels) MP" }

    /// Rough file size and what the mode is for, in words a newcomer can choose by — the camera's format menu is
    /// the only place most people meet these (ProRAW ~1.6 MB a MP, HEIF ~0.2, single-frame RAW ~0.85, measured).
    var detail: String {
        let mb = Double(megapixels) * (format == .heif ? 0.2 : format == .raw ? 0.85 : 1.6)
        let size = mb >= 10 ? String(format: String(localized: "约 %.0f MB"), mb) : String(format: String(localized: "约 %.1f MB"), mb)
        switch (format, megapixels) {
        case (.heif, 40...): return size + String(localized: " · 细节最多")
        case (.heif, 20...): return size + String(localized: " · 细节和体积平衡")
        case (.heif, _): return size + String(localized: " · 最省空间")
        case (.proRAW, 40...): return size + String(localized: " · 后期空间最大")
        case (.proRAW, _): return size + String(localized: " · 原始数据，文件小一些")
        case (.raw, _): return size
        }
    }

    /// The modes a lens offers: largest first, ProRAW, then single-frame RAW, then HEIF.
    static func available(sizes: [Int], proRAW: Bool, bayer: Bool = false) -> [CaptureMode] {
        let big = sizes.sorted(by: >)
        let pro = proRAW ? big.filter { $0 == 12 || $0 >= 40 }.map { CaptureMode(format: .proRAW, megapixels: $0) } : []
        let raw = bayer ? [CaptureMode(format: .raw, megapixels: 12)] : []
        return pro + raw + big.map { CaptureMode(format: .heif, megapixels: $0) }
    }

    /// Every mode an iPhone with a 48 MP camera has (for Settings, where no lens is open).
    static let all: [CaptureMode] = available(sizes: [48, 24, 12], proRAW: true, bayer: true)
}
