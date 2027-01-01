//  RollMeter.swift — light and distance for the film camera, in numbers only: what the phone's camera says of the scene, what
//  the film makes of the rings as they stand, and how the phone then has to take the picture. The phone's lens has one
//  opening; the film camera's is made up for in the exposure and in how far out of focus things fall.

import Foundation

struct RollMeter: Equatable, Sendable {
    /// Seconds × ISO the phone's own meter asks for here, through its lens (`aperture`).
    var light = 0.0
    var aperture = 1.78
    /// Where the autofocus has the lens: 0 nearest … 1.
    var lens = 0.8
    /// The nearest it focuses, metres.
    var nearest = 0.2
    var seconds = 1e-5...1.0
    var iso = 50.0...6400.0

    // MARK: light

    /// The film's speed, from its name ("Portra 400", "HP5 Plus 400", "E100"): the first word that begins with a number, else
    /// the first with one in it. Double-X goes by a number that is none (5222).
    static func speed(ofFilm name: String) -> Double {
        let words = name.split(separator: " ")
        let word = words.first { $0.first?.isNumber == true } ?? words.first { $0.contains(where: \.isNumber) }
        let n = word.flatMap { Double($0.filter(\.isNumber)) } ?? 100
        return n > 3200 ? 250 : n
    }

    /// How far over (+) or under (−) the film is exposed with the rings as they are, in stops.
    func error(seconds: Double, stop: Double, speed: Double) -> Double {
        guard light > 0, seconds > 0 else { return 0 }
        return log2(seconds * speed / (stop * stop)) - log2(light / (aperture * aperture))
    }

    /// The phone's exposure for a picture this long: a stop under its own meter (one frame of the sensor has little room above
    /// white; the develop meters it up again, and the film's own error goes on there). Shorter where that is still too much light.
    func exposure(seconds asked: Double) -> (seconds: Double, iso: Double) {
        let want = light / 2, t = min(max(asked, seconds.lowerBound), seconds.upperBound), i = want / t
        if i < iso.lowerBound { return (min(max(want / iso.lowerBound, seconds.lowerBound), t), iso.lowerBound) }
        return (t, min(i, iso.upperBound))
    }

    // MARK: distance

    /// The marks on the distance ring, evenly spaced; the ring's 0…1 as 1/metres, which goes evenly between them.
    static let marks: [Double] = [.infinity, 10, 5, 3, 2, 1.5, 1.2, 1, 0.8, 0.7]
    static func nearness(ring: Double) -> Double {
        let at = min(max(ring, 0), 1) * Double(marks.count - 1), k = min(Int(at), marks.count - 2), t = at - Double(k)
        return (1 - t) / marks[k] + t / marks[k + 1]
    }

    /// Where the phone's lens stands for something far away.
    /// shortcut: one number for every phone (iOS gives no distances); the ring's metres are off where a phone's differs, its focus is not — the double image and the picture go by the same number.
    static let far = 0.85

    /// 1/metres of what is in the middle of the picture.
    var subject: Double { max(0, (1 - lens / Self.far) / nearest) }

    /// The ring is near enough for the picture to be sharp: what a 28 mm lens at that stop still draws within 0.03 mm.
    func sharp(ring: Double, stop: Double, slack: Double = 1) -> Bool { abs(ring - subject) < 0.03 / 784 * 1000 * stop * slack }

    /// The phone's lens for a picture with the ring at `ring` (1/metres). What is off the ring's distance falls as far out of
    /// focus as a 28 mm lens at that stop throws it: the phone's small sensor needs more, or at f/16 less, for the same.
    func lens(ring: Double, stop: Double) -> Double {
        min(max(Self.far * (1 - max(subject + (ring - subject) * 7.2 / stop, 0) * nearest), 0), 1)
    }

    // MARK: the frame

    /// The film camera's lens, in millimetres, and the share of the phone's 4:3 picture its 36 × 24 frame takes.
    static let millimetres = 28
    static func frame(phone mm: Int) -> (width: Double, height: Double) {
        let w = min(Double(mm) * 1.039 / Double(millimetres), 1)            // 4:3 on the same diagonal is 34.6 mm wide
        return (w, w * 8 / 9)
    }
}
