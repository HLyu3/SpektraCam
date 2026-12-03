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
        if lensesOnly { return own }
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

    var nearestStop: Int? {
        stops.min { abs(log(Double($0) / focal)) < abs(log(Double($1) / focal)) }
    }

    /// Go to a focal length: the longest lens at or under it, zoomed the rest of the way.
    func aim(_ mm: Double) {
        let lenses = camera.lenses
        guard let widest = lenses.first else { return }
        let longest = lenses.last!
        var target = min(max(mm, Double(widest.millimetres)), Double(longest.millimetres) * 4)
        var pick = lenses.last { Double($0.millimetres) <= target + 0.01 } ?? widest
        if lensesOnly {
            // the nearest lens, at its own length
            pick = lenses.min { abs(log(Double($0.millimetres) / target)) < abs(log(Double($1.millimetres) / target)) } ?? widest
            target = Double(pick.millimetres)
        }
        focal = target
        let changed = lens != pick.id
        lens = pick.id
        if changed { camera.use(pick.device, zoom: target / Double(pick.millimetres)) }
        else { camera.setZoom(target / Double(pick.millimetres)) }
    }

    func shoot() {
        pending += 1
        withAnimation(.easeOut(duration: 0.06)) { blink = true }
        withAnimation(.easeIn(duration: 0.2).delay(0.06)) { blink = false }
        var shotLook = model.rollRecipe(roll, paper: rollPaper)
        // The exposure dragged in the viewfinder (the sun) is the photographer's: kept in the photo as its exposure
        // compensation, on top of the develop's own meter — which otherwise re-metered it away. Not in manual mode.
        if !status.manual, abs(status.bias) >= 0.05 {
            shotLook?.params[FilmParam.exposureCompensation.key] = (Double(status.bias) * 10).rounded() / 10
        }
#if DEBUG
        let meterFrame = finder.debugFrame, meterMethod = shotLook?.exposureMethod ?? "balanced"
#endif
        let format = chosen, film = roll, look = shotLook, develop = true, flashMode = CameraController.Flash(rawValue: flash) ?? .off, save = toPhotos
        Task {
            defer { pending -= 1 }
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
                problem = String(localized: "拍摄失败：\(error.localizedDescription)")
            }
        }
    }
}
