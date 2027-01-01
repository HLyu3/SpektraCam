//  RollState.swift — what the film camera's mechanism knows and allows, without a picture of it: the back, the cassette, the
//  leader, the winding, the shutter, the rewind. As a real one: it does not fire unwound, it does not mind being wound
//  without film, and it stops half way through a stroke when the roll is at its end. Kept between launches.

import Foundation

struct RollState: Codable, Equatable {
    /// The roll: a film's id, and the pictures on it.
    var film = "kodak_portra_400"
    var length = RollState.trial
    /// The first roll is a short one: through every step after a few pictures.
    static let trial = 3

    var open = false
    var cassette = false            // in its chamber
    var hooked = false              // the leader is on the take-up spool
    var rewound = false             // all the film is back in the cassette
    /// Marks the counter has gone on since the back was closed: 0 = S, 2 = the first picture.
    var count = 0
    /// Winds made with the back open: the first is only the leader's.
    var openWinds = 0
    /// Film on the spool, in frames.
    var pulled = 0
    var wound = false               // the shutter is cocked
    var stroke = 0.0                // of the wind under way, 0…1
    var releasing = false           // the rewind button is in: the sprocket runs free
    var turned = 0.0                // the crank's turns so far
    /// The back was opened on film that was still out.
    var fogged = false

    /// Where the rings stand: places in `RollCamera.shutters` and `.apertures` (1/125, f/5.6), and the distance ring's 0 (∞) … 1.
    var speed = 3
    var stop = 3
    var distance: Float = 0

    static let key = "SpektraLab.rollCamera"
    static func saved() -> RollState {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(RollState.self, from: $0) } ?? RollState()
    }

    enum Step: Equatable { case openBack, insert, hook, windOpen, close, fogging, blank(fire: Bool), notCaught, wind, shoot, end, crank, openToTake, take }

    /// The picture the next release makes: 1, 2, 3 …; nil for a blank one.
    var frame: Int? { hooked && !open && !rewound && count >= 2 ? count - 1 : nil }
    /// What the counter shows for it. The phone's camera and this one count as one, `next` being the number the next picture
    /// gets on either: with the shutter cocked that one, before it the last one taken.
    func number(next: Int) -> Int? { frame == nil ? nil : wound ? next : (next + 34) % 36 + 1 }
    /// The film is all out: the next stroke stops half way.
    var atEnd: Bool { hooked && !wound && pulled >= length + 2 }
    /// The crank's turns that bring all of it back.
    var turnsBack: Double { 2 + Double(pulled) * 0.16 }

    /// What one does next.
    var step: Step {
        if open {
            if !cassette { return .insert }
            if rewound { return .take }
            if !hooked { return .hook }
            if fogged { return .fogging }
            return openWinds == 0 ? .windOpen : .close
        }
        if !cassette { return .openBack }
        if rewound { return .openToTake }
        if !hooked { return .notCaught }
        if releasing { return .crank }
        if atEnd { return stroke >= 0.45 ? .end : .wind }           // found out by the lever, as on a real one
        if count < 2 { return .blank(fire: wound) }
        return wound ? .shoot : .wind
    }

    // MARK: what the hand does

    /// Pulls the rewind knob up: the back springs open, the counter goes back to S.
    mutating func openBack() {
        guard !open else { return }
        if hooked, pulled > 1 { fogged = true }
        open = true; count = 0; openWinds = 0
    }

    mutating func close() { open = false; count = 0 }

    mutating func insert() -> Bool {
        guard open, !cassette else { return false }
        cassette = true; hooked = false; rewound = false; releasing = false; pulled = 0; turned = 0; fogged = false; openWinds = 0
        return true
    }

    mutating func hook() -> Bool {
        guard open, cassette, !hooked, !rewound else { return false }
        hooked = true; pulled = 0
        return true
    }

    /// The cassette out: done, or given up with the leader still loose.
    mutating func take() -> Bool {
        guard open, cassette, !hooked else { return false }
        cassette = false; rewound = false; pulled = 0
        return true
    }

    enum Wind: Equatable { case moving, done, locked, stuck }

    /// The lever at `to` (0…1) of its way. It cannot be wound twice, and at the roll's end it stops half way.
    mutating func wind(to: Double) -> Wind {
        if wound { return .locked }
        if atEnd, to > 0.45 { stroke = 0.45; return .stuck }
        guard to > stroke else { return .moving }
        stroke = min(to, 1)
        guard stroke >= 1 else { return .moving }
        stroke = 0; wound = true
        if hooked { pulled += 1; releasing = false }           // winding springs the rewind button out again
        if open { if hooked { openWinds += 1 } } else { count = min(count + 1, 39) }
        return .done
    }

    enum Release: Equatable { case blocked, blank, picture(Int) }

    mutating func release() -> Release {
        guard wound else { return .blocked }
        wound = false
        return frame.map { .picture($0) } ?? .blank
    }

    mutating func pressRewind() { if cassette, !rewound { releasing = true; stroke = 0 } }

    enum Crank: Equatable { case blocked, turning, free }

    /// Turns the rewind crank. The film holds it until the rewind button is in; `free` when the leader slips off the spool.
    mutating func crank(by turns: Double) -> Crank {
        guard cassette, !rewound, hooked else { return .turning }        // nothing on it: it just turns
        guard releasing else { return .blocked }
        turned += max(turns, 0)
        guard turned >= turnsBack else { return .turning }
        hooked = false; rewound = true; releasing = false; pulled = 0; turned = 0
        return .free
    }
}
