//  ShotPlace.swift — 拍摄地点: where the phone is, written into the file of each shot of either camera. Off until Settings ›
//  相机 › 拍摄地点 turns it on; it is looked up only while a camera is up, and goes nowhere but into the file.

import CoreLocation
import ImageIO
import os

extension CLLocation {
    /// Exif's words for a place: degrees without a sign and the letter beside them, the time in UTC.
    var gps: [String: Any] {
        let c = coordinate
        var out: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: abs(c.latitude), kCGImagePropertyGPSLatitudeRef: c.latitude < 0 ? "S" : "N",
            kCGImagePropertyGPSLongitude: abs(c.longitude), kCGImagePropertyGPSLongitudeRef: c.longitude < 0 ? "W" : "E",
            kCGImagePropertyGPSHPositioningError: horizontalAccuracy
        ]
        if verticalAccuracy > 0 {
            out[kCGImagePropertyGPSAltitude] = abs(altitude)
            out[kCGImagePropertyGPSAltitudeRef] = altitude < 0 ? 1 : 0
        }
        let t = Calendar(identifier: .gregorian).dateComponents(in: .gmt, from: timestamp)
        out[kCGImagePropertyGPSDateStamp] = String(format: "%04d:%02d:%02d", t.year ?? 0, t.month ?? 0, t.day ?? 0)
        out[kCGImagePropertyGPSTimeStamp] = String(format: "%02d:%02d:%02d", t.hour ?? 0, t.minute ?? 0, t.second ?? 0)
        return out as [String: Any]
    }
}

#if os(iOS)      // the tests compile the above for the Mac, which has no CLServiceSession
@MainActor
enum ShotPlace {
    nonisolated static let key = "SpektraLab.cameraPlace"

    /// A camera's page is up (`CameraController.start` / `stop`).
    static var cameraUp = false { didSet { refresh() } }
    /// The app is in the background: nothing comes in there, and the last place may be miles off on the way back.
    static var away = false { didSet { refresh() } }
    private static var watch: Task<Void, Never>?
    nonisolated private static let last = OSAllocatedUnfairLock<CLLocation?>(initialState: nil)

    /// Starts or stops looking, by the setting and the two above.
    static func refresh() {
        let wanted = cameraUp && !away && UserDefaults.standard.bool(forKey: key)
        guard wanted != (watch != nil) else { return }
        watch?.cancel()
        watch = nil
        last.withLock { $0 = nil }
        guard wanted else { return }
        watch = Task {
#if DEBUG
            if let place = DebugHooks.place { last.withLock { $0 = place }; return }
#endif
            var session: AnyObject?
            if #available(iOS 18.0, *) { session = CLServiceSession(authorization: .whenInUse) }
            defer { if #available(iOS 18.0, *) { (session as? CLServiceSession)?.invalidate() } }
            do {
                // The last one holds while nothing comes: iOS stops sending when the phone lies still.
                for try await update in CLLocationUpdate.liveUpdates() {
                    guard !Task.isCancelled else { return }
                    guard let l = update.location, l.horizontalAccuracy > 0, l.timestamp.timeIntervalSinceNow > -300 else { continue }
                    if gps == nil { NSLog("SpektraLab place: known within %.0f m", l.horizontalAccuracy) }       // where is nobody's business
                    last.withLock { $0 = l }
                }
            } catch { NSLog("SpektraLab place: %@", String(describing: error)) }
        }
    }

    /// Asks for the permission where it was never asked; true when shots can have their place.
    static func ask() async -> Bool {
        guard #available(iOS 18.0, *), !Older.forced else { return await PlaceQuestion().ask() }
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        do {
            for try await d in session.diagnostics where !d.authorizationRequestInProgress {
                return !(d.authorizationDenied || d.authorizationDeniedGlobally || d.authorizationRestricted)
            }
        } catch { NSLog("SpektraLab place: %@", String(describing: error)) }
        return false
    }

    /// For the shot being taken now; nil = not wanted, not allowed, or not known yet.
    nonisolated static var gps: [String: Any]? { last.withLock { $0 }?.gps }
}

/// iOS 17 asks through a manager, and tells its delegate the answer.
@MainActor private final class PlaceQuestion: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var answer: CheckedContinuation<Void, Never>?

    func ask() async -> Bool {
        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { answer = $0; manager.delegate = self; manager.requestWhenInUseAuthorization() }
        }
        return [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
    }

    /// Called at once too, before there is an answer.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined else { return }
        MainActor.assumeIsolated { answer?.resume(); answer = nil }
    }
}
#endif
