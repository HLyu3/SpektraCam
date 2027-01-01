//  FilmClip.swift — a video shot on film and not developed yet: its original (Apple Log, as the camera saw it), the look it was
//  shot with, the exposure the viewfinder showed at each moment, and what its print should be. Rules only; kept in
//  `<videos>/clips.json`.

import Foundation

struct FilmClip: Codable, Identifiable, Equatable {
    struct Exposure: Codable, Equatable { var at: Double; var ev: Double }

    var id = UUID()
    var taken = Date()
    /// The original, in the clips' folder.
    var file: String
    var look: PhotoRecipe
    /// The original's colour space, and the print's codec and colour space (`VideoSettings`' raw values).
    var negative: String
    var codec: String
    var space: String
    var size: String
    var fps: Int
    /// Degrees clockwise it is turned for playback.
    var turn: Double = 0
    var seconds: Double = 0
    var exposures: [Exposure] = []
    /// Its print is in Photos.
    var printed: Date?
    /// Why it could not be developed, the last time.
    var problem: String?

    /// Frames in one piece of the print. A piece is a file of its own until all are there: what is done stays done when the app
    /// is left or closed in between.
    static let piece = 60

    static func pieces(frames: Int) -> Int { (frames + piece - 1) / piece }

    /// The exposure at a moment: straight between the ones noted, the nearest beyond them.
    func ev(at t: Double) -> Double {
        guard let next = exposures.firstIndex(where: { $0.at >= t }) else { return exposures.last?.ev ?? 0 }
        guard next > 0 else { return exposures[0].ev }
        let a = exposures[next - 1], b = exposures[next]
        return a.ev + (b.ev - a.ev) * (t - a.at) / max(b.at - a.at, 1e-9)
    }

    /// Notes the exposure shown at a moment, if it is another one than the last.
    mutating func note(_ ev: Double, at t: Double) { Self.note(ev, at: t, in: &exposures) }

    static func note(_ ev: Double, at t: Double, in list: inout [Exposure]) {
        guard let last = list.last else { list.append(Exposure(at: t, ev: ev)); return }
        guard abs(last.ev - ev) >= 0.01 else { return }
        // Held until now, then moved: without the first of the two a long hold became a slow slide.
        if list.count == 1 || t - last.at > 0.2 { list.append(Exposure(at: max(last.at, t - 0.05), ev: last.ev)) }
        list.append(Exposure(at: t, ev: ev))
    }

    /// What the engine is told for the frame at `t`: the look, exposed as the viewfinder showed it, no meter of its own (it
    /// would breathe from frame to frame), and nothing that belongs to a single photograph.
    func delta(at t: Double, filmName: String, aspect: Double) -> [String: ParamValue] {
        var d = look.engineDelta(filmName: filmName, imageAspect: aspect, stamp: PhotoStamp())
        let key = FilmParam.exposureCompensation.key
        d[key] = .number(min(max((look.params[key] ?? 0) + ev(at: t), -8), 8))
        for (k, v) in ["auto_exposure", "overscan_active", "date_imprint_active", "scene_latitude_active"].map({ ($0, ParamValue.bool(false)) }) { d[k] = v }
        d[ParamDefaults.productDefaultsKey] = .bool(true)
        return d
    }
}
