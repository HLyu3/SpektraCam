//  CameraView+Zoom.swift — focal-length stops, pinch zoom and lens changes. Split out of CameraView.swift (2026-12-03).

import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

extension CameraView {
    // MARK: focal length

    /// The stops in the lens row: each lens's own, and twice the main and the telephoto where the sensor crops 2×
    /// natively (Apple's 2× and 8× on a 17 Pro) — on a 12 MP sensor that stop would only be digital zoom.
    var stops: [Int] {
        let own = camera.lenses.map(\.millimetres)
        let doubled = camera.lenses.filter { $0.device.deviceType != .builtInUltraWideCamera && $0.nativeDouble }
        return Array(Set(own + doubled.map { $0.millimetres * 2 })).sorted()
    }

    /// The main camera's focal length: 1× (24 mm on a 48 MP main camera, 26 before).
    var mainMM: Double {
        Double(camera.lenses.first { $0.device.deviceType == .builtInWideAngleCamera }?.millimetres ?? 24)
    }

    /// A focal length as the Camera app names its zoom: 0.5, 1, 2, 4, 8; between stops one decimal (1.7).
    func zoomText(_ mm: Double) -> String {
        let f = mm / mainMM
        // Apple's names for its lenses: 100 mm over a 24 mm main is 4.17, called 4; 13 mm is 0.54, called 0.5.
        if let named = [0.5, 1, 2, 3, 4, 5, 8, 10].first(where: { abs(f / $0 - 1) < 0.1 }) {
            return named < 1 ? "0.5" : "\(Int(named))"
        }
        return String(format: "%.1f", f)
    }

    /// A lens row label: the zoom (the chosen one with ×, as the Camera app does) or the focal length.
    func lensText(_ mm: Double, selected: Bool) -> String {
        if lensLabel == "mm" { return "\(Int(mm.rounded()))" }
        // "0.5" in full (the owner prefers it to Camera's ".5"); the label is fixed-size, so it is never cut off.
        return zoomText(mm) + (selected ? "×" : "")
    }

    /// How far a hand zoom crops into the lens in use: five times its own view (the owner, 2026-12-12).
    static let cropReach = 5.0

    /// The lens in use (the page's choice, else the one the focal length falls on).
    var lensInUse: CameraController.Lens? {
        camera.lenses.first { $0.id == lens } ?? camera.lenses.last { Double($0.millimetres) <= focal + 0.01 }
    }

    /// The stop the zoom counts from: the last one tapped, else the lens in use's own length.
    var base: Double? {
        if baseStop > 0, lensOf(baseStop)?.id == lensInUse?.id { return Double(baseStop) }
        return lensInUse.map { Double($0.millimetres) }
    }

    /// The focal lengths a hand zoom covers: each stop its own range, from itself to `cropReach` times it (0.5 → 2.5,
    /// 1 → 5, 2 → 10, 4 → 20, 8 → 40), all on that stop's lens — past the next lens's length too, without changing
    /// lenses (each change stalled the picture). The stops change ranges (the owner, 2026-12-12).
    var lensRange: ClosedRange<Double>? {
        base.map { $0...$0 * Self.cropReach }
    }

    /// The lens a stop belongs to: the longest at or under it (2× is the main camera's, 8× the telephoto's).
    func lensOf(_ mm: Int) -> CameraController.Lens? { camera.lenses.last { $0.millimetres <= mm } }

    /// The lit stop: the one whose range the zoom is in.
    var nearestStop: Int? {
        if let b = base, stops.contains(Int(b)) { return Int(b) }
        return stops.min { abs(log(Double($0) / focal)) < abs(log(Double($1) / focal)) }
    }

    /// A lens change with the picture held still while the session swaps cameras: the swap stalls the frames for a
    /// moment and the live preview cut to the new lens with a jump (the owner: "not smooth"). `then` runs once the new
    /// lens's frames are showing.
    func handOver(_ device: AVCaptureDevice, zoom: Double, then: (@MainActor @Sendable () -> Void)? = nil) {
        let token = UUID()
        handToken = token
        handingOver = true
        finder.hold()
        camera.use(device, zoom: zoom) {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))      // the new lens's first frames
                guard handToken == token else { return }
                finder.release()
                then?()
                try? await Task.sleep(for: .milliseconds(150))
                if handToken == token { handingOver = false }
            }
        }
    }

    /// Go to a focal length: the longest lens at or under it, zoomed the rest of the way. `hold` false: the caller
    /// holds the picture itself (the front / back flip).
    func aim(_ mm: Double, hold: Bool = true) {
        let midGlide = glideTask != nil          // the camera may still be on the old lens: `lens` already says the new
        glideTask?.cancel()
        glideTask = nil
        let lenses = camera.lenses
        guard let widest = lenses.first else { return }
        let longest = lenses.last!
        let target = min(max(mm, Double(widest.millimetres)), Double(longest.millimetres) * 4)
        let pick = lenses.last { Double($0.millimetres) <= target + 0.01 } ?? widest
        focal = target
        let changed = lens != pick.id || midGlide
        lens = pick.id
        if changed {
            if hold && ready && !reduceMotion { handOver(pick.device, zoom: target / Double(pick.millimetres)) }
            else { camera.use(pick.device, zoom: target / Double(pick.millimetres)) }
        }
        else { camera.setZoom(target / Double(pick.millimetres)) }
    }

    /// A zoom by hand (a drag along the stops, a pinch): it catches on a stop it comes near, with a tick, as Camera's dial.
    func handZoom(_ mm: Double) {
        guard glideTask == nil else { return }   // a tapped stop is still on its way: the camera is mid-change
        let catchAt = 0.035      // doublings either side of a stop
        let range = lensRange
        var target = mm
        // A hand zoom stays within the lens in use, as other camera apps do: crossing into the next lens swaps cameras,
        // and every crossing stalled the picture under the finger. The lens stops change lenses (the owner, 2026-12-12;
        // Apple's virtual triple camera crossed smoothly but takes no manual shutter, ISO or white balance).
        if let range {
            let held = min(max(target, range.lowerBound), range.upperBound)
            if held != target && abs(focal - held) > 0.01 { stopTick += 1 }      // a tick at the lens's end
            target = held
        }
        let own = base.map { [$0] } ?? []
        if let stop = own.first(where: { abs(log2(mm / $0)) < catchAt }) { target = stop }
        // A tick on arriving at a stop, or on passing one strictly between the last zoom and this one (a fast hand).
        let lo: Double = min(focal, target), hi: Double = max(focal, target)
        let marks: [Double] = own
        let arrived = marks.contains(target) && abs(focal - target) > 0.01
        let passed = marks.contains { (s: Double) -> Bool in s > lo + 0.01 && s < hi - 0.01 }
        let crossed = arrived || passed
        if crossed { stopTick += 1 }
        // On the lens in use, cropping: `aim` would pick the longest lens under the focal length and change cameras.
        guard let l = lensInUse else { aim(target); return }
        focal = target
        lens = l.id
        camera.setZoom(target / Double(l.millimetres))
    }

    /// Glide speed between stops, in doublings a second: 1× → 4× (two doublings) in about half a second.
    static let glideRate: Double = 4.5

    /// A stop tapped: the zoom glides there as Camera's does, instead of cutting. Lenses are separate cameras here, so
    /// across a lens change the WIDER lens does the gliding (digitally) and the other one takes over at the same view:
    /// going longer, the current lens zooms in to the new lens's view first; going shorter, the new lens comes in at
    /// the old view and zooms out. Bayer RAW cannot zoom at all, so there (and under Reduce Motion) it cuts.
    func glide(to mm: Double) {
        let lenses = camera.lenses
        // Single-frame RAW cuts: the sensor cannot zoom, and the enlarged picture (`finderZoom`) would show the new
        // stop's crop of the old lens while it glided.
        guard !reduceMotion, chosen != .raw, let widest = lenses.first, let current = lenses.first(where: { $0.id == lens }) else {
            baseStop = Int(mm); aim(mm); return
        }
        let target = min(max(mm, Double(widest.millimetres)), Double(lenses.last!.millimetres) * 4)
        let pick = lenses.last { Double($0.millimetres) <= target + 0.01 } ?? widest
        // A tap while a glide is still zooming in on the old lens: `lens` already names the new one, so the glide's
        // plan (and `aim`'s "same lens") would ramp the wrong camera and the tap seemed to do nothing. Go straight
        // there instead; `use` swaps only if the camera really is another one. The same stop again: nothing to do.
        if glideTask != nil {
            if baseStop == Int(mm) { return }
            glideTask?.cancel()
            glideTask = nil
            baseStop = Int(mm)
            focal = target
            lens = pick.id
            handOver(pick.device, zoom: target / Double(pick.millimetres))
            return
        }
        baseStop = Int(mm)
        let from = focal
        func seconds(_ a: Double, _ b: Double) -> Double { abs(log2(b / a)) / Self.glideRate }
        glideTask?.cancel()
        focal = target
        lens = pick.id
        let rate = Float(Self.glideRate)
        if pick.id == current.id {
            camera.rampZoom(target / Double(current.millimetres), rate: rate)
        } else if target > from {
            // In on the current lens up to the new lens's own view, hand over, then on in the new one if needed.
            let handOver = Double(pick.millimetres)
            camera.rampZoom(handOver / Double(current.millimetres), rate: rate)
            glideTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds(from, handOver)))
                guard !Task.isCancelled else { return }
                glideTask = nil          // queued on the camera now: later taps go after it
                self.handOver(pick.device, zoom: 1) {
                    if target > handOver + 0.01 { camera.rampZoom(target / handOver, rate: rate) }
                }
            }
        } else {
            // The new (wider) lens comes in at the view we had, then zooms out to the stop.
            handOver(pick.device, zoom: from / Double(pick.millimetres)) {
                camera.rampZoom(target / Double(pick.millimetres), rate: rate)
            }
        }
    }

    /// One press, one picture of that moment: while the camera cannot expose yet the press is not taken (`ShutterGate`).
    func shoot() {
        guard let ticket = camera.gate.take() else { return }
        pending += 1
        withAnimation(.easeOut(duration: 0.06)) { blink = true }
        withAnimation(.easeIn(duration: 0.2).delay(0.06)) { blink = false }
        var shotLook = model.rollRecipe(roll, paper: rollPaper)
        // The exposure dragged in the viewfinder (the sun) is the photographer's: kept in the photo as its exposure
        // compensation, on top of the develop's own meter — which otherwise re-metered it away. Not in manual mode.
        // A recipe's own compensation stays under it: the viewfinder shows the two together.
        if !status.manual, abs(status.bias) >= 0.05 {
            let key = FilmParam.exposureCompensation.key
            let ev = (shotLook?.params[key] ?? 0) + Double(status.bias)
            shotLook?.params[key] = (min(max(ev, -3), 3) * 10).rounded() / 10
        }
#if DEBUG
        let meterFrame = finder.debugFrame, meterMethod = shotLook?.exposureMethod ?? "balanced"
#endif
        let format = chosen, film = roll, look = shotLook, develop = true, flashMode = CameraController.Flash(rawValue: flash) ?? .off, save = toPhotos
        Task {
            defer { pending -= 1; camera.gate.release(ticket) }      // however the shot ended, the shutter opens again
            do {
                let result = try await camera.capture(format, flash: flashMode)
#if DEBUG
                // The viewfinder's meter against the engine's on this shot (the film view's brightness check).
                if let meterFrame, result.isRAW {
                    let data = result.data
                    Task.detached { NSLog("SpektraLab shot meter: %@", ImageDecoder.debugMeterCompare(frame: meterFrame, data: data, method: meterMethod)) }
                }
#endif
                let thumb = film.isEmpty
                    ? await model.addShotToPhotos(result.data, isRAW: result.isRAW)
                    : await model.addCapturedShot(result.data, isRAW: result.isRAW, look: look ?? .standard, toPhotos: save,
                                                  develop: develop, zoom: result.zoom, askedLongEdge: result.askedLongEdge)
                if let thumb {
                    last = thumb
                    lastPlain = film.isEmpty
                    shot += 1
                }
            } catch {
                NSLog("SpektraLab capture failed: %@", String(describing: error))
                // A note that goes again: over the viewfinder it stayed through every good shot after it.
                model.libraryMessage = String(localized: "拍摄失败：\(error.localizedDescription)")
            }
        }
    }
}
