//  FilmRoll.swift — a roll that is out of the camera: its pictures, how far its developing has come, and what the bath, the
//  enlarger and the hand do to them. Rules only, no picture of it (`Darkroom`), kept in `<library>/roll/rolls.json`.

import Foundation

struct RollShot: Codable, Equatable {
    let file: String
    let isRAW: Bool
    let film: String
    /// Its number on the counter (`CameraBody`), 1 … 36.
    let frame: Int
    /// Over (+) or under (−) exposed for the film's own speed, in stops.
    let ev: Double
    /// The film camera's frame, as a share of the phone's picture held on its side.
    let width: Double, height: Double
    /// The back was opened on it: 1…4, the outermost turn on the spool the worst.
    var fog: Int? = nil
    /// The library's photo it became.
    var printed: UUID? = nil
}

/// What a film is developed in. The times are the real ones (minutes); the clock runs them in seconds.
enum FilmProcess: String {
    case silver, c41, e6

    init(_ stock: Stock?) { self = stock?.monochrome == true ? .silver : stock?.type == .positive ? .e6 : .c41 }

    enum Liquid { case developer, colour, stop, fix, blix, water }

    struct Bath: Equatable {
        let liquid: Liquid
        /// By the book, and how long that takes here.
        let minutes: Double, seconds: Double
        /// How often the tank is turned over in it.
        let turns: Int
    }

    var baths: [Bath] {
        switch self {
        case .silver: [Bath(liquid: .developer, minutes: 8, seconds: 18, turns: 6), Bath(liquid: .stop, minutes: 0.5, seconds: 4, turns: 1),
                       Bath(liquid: .fix, minutes: 5, seconds: 8, turns: 2), Bath(liquid: .water, minutes: 5, seconds: 5, turns: 1)]
        case .c41: [Bath(liquid: .colour, minutes: 3.25, seconds: 18, turns: 6), Bath(liquid: .blix, minutes: 6.5, seconds: 9, turns: 2),
                    Bath(liquid: .water, minutes: 3, seconds: 5, turns: 1)]
        case .e6: [Bath(liquid: .developer, minutes: 6.5, seconds: 18, turns: 6), Bath(liquid: .colour, minutes: 6, seconds: 8, turns: 2),
                   Bath(liquid: .blix, minutes: 10, seconds: 8, turns: 2), Bath(liquid: .water, minutes: 4, seconds: 5, turns: 1)]
        }
    }

    /// The first developer's time grows by this for each stop the film comes out denser.
    var perStop: Double { switch self { case .silver: 1.4; case .c41: 1.17; case .e6: 1.3 } }

    func minutes(push: Double) -> Double { baths[0].minutes * pow(perStop, push) }
}

/// The developing tank, step by step.
struct FilmTank: Codable, Equatable {
    enum Step: String, Codable { case load, lid, pour, work, open, hang, done }
    var step = Step.load
    /// The bath that is in the tank, or is to be poured next.
    var bath = 0
    /// Film on the reel, 0…1.
    var wound = 0.0
    /// The clock since this bath was poured, in minutes; how often the tank was turned over in it.
    var clock = 0.0, turns = 0
    /// What the first developer did, in stops.
    var push = 0.0

    mutating func wind(by share: Double) {
        guard step == .load else { return }
        wound = min(wound + max(share, 0), 1)
        if wound >= 1 { step = .lid }
    }

    mutating func close() { if step == .lid { step = .pour } }

    mutating func pour() { if step == .pour { step = .work; clock = 0; turns = 0 } }

    /// The clock goes on, and after the bell at a third of the pace: the tank still has to be carried to the sink. Only the first
    /// developer goes on working then; the others are done when they are done.
    mutating func tick(_ seconds: Double, _ process: FilmProcess) {
        guard step == .work else { return }
        let b = process.baths[bath], late = ready(process)
        clock = min(clock + seconds * b.minutes / b.seconds * (late ? 0.3 : 1), bath == 0 ? process.minutes(push: 2) : b.minutes)
    }

    mutating func turn() { if step == .work { turns += 1 } }

    /// How often it should have been turned over by now: twice at once, the rest spread over the time.
    func due(_ process: FilmProcess) -> Int {
        let b = process.baths[bath], share = clock / b.minutes
        let first = min(2, b.turns)
        return first + Int(Double(b.turns - first) * min(share * 1.15, 1))
    }

    /// The bell: this bath has had its time.
    func ready(_ process: FilmProcess) -> Bool { clock >= process.baths[bath].minutes - 1e-9 }

    /// Poured out: not before its time.
    mutating func empty(_ process: FilmProcess) -> Bool {
        guard step == .work, ready(process) else { return false }
        let all = process.baths
        if bath == 0 {
            var stops = log(clock / all[0].minutes) / log(process.perStop)
            if stops <= 0.7 { stops = 0 }                                                     // a hand is not a stop-watch
            // Left standing, the developer is spent where the film is dense: half a stop at the most.
            push = min(stops, 2) - 0.5 * (1 - min(Double(turns) / Double(all[0].turns), 1))
        }
        bath += 1
        step = bath < all.count ? .pour : .open
        if step == .open { bath = all.count - 1 }
        return true
    }

    mutating func open() { if step == .open { step = .hang } }
    mutating func hang() { if step == .hang { step = .done } }
}

struct FilmRoll: Codable, Equatable, Identifiable {
    var id = UUID()
    let film: String
    let length: Int
    var out = Date()
    var shots: [RollShot]
    var tank: FilmTank? = nil
    /// Developed: how many stops further than by the book. nil = the film has not been developed.
    var push: Double? = nil

    var developed: Bool { push != nil }
    var left: [RollShot] { shots.filter { $0.printed == nil } }

    /// The enlarger's time for an ordinary print, and the times its clock can be set to: a quarter of a stop apart.
    static let seconds = 8.0, marks = -8...8
    static func seconds(at mark: Int) -> Double { seconds * pow(2, Double(mark) / 4) }

    /// The look of one of its pictures: the film as it was exposed and developed, on `paper`, under the enlarger for `mark`.
    func look(of shot: RollShot, on base: PhotoRecipe, slide: Bool, paper: String? = nil, mark: Int = 0) -> PhotoRecipe {
        var look = base
        let push = push ?? 0
        func add(_ p: FilmParam, _ by: Double, _ start: Double = 0, _ range: ClosedRange<Double>) {
            guard abs(by) >= 0.005 else { return }
            look.params[p.key] = (min(max((look.params[p.key] ?? start) + by, range.lowerBound), range.upperBound) * 100).rounded() / 100
        }
        // Longer in the developer: harder, coarser, and denser, so that in the enlarger's usual time it prints lighter (measured: a
        // stop short of light and a stop pushed is as bright as neither). The engine's `density_curve_gamma` is not that: its couplers
        // answer, and the print comes out flatter. A slide is what it is, with no enlarger to print it by.
        if abs(push) >= 0.05 { var a = look.adjustments ?? Adjustments(); a.contrast = min(max(a.contrast + (Self.harder * push).rounded(), -50), 50); look.adjustments = a }
        add(.grainAmount, 0.15 * push, 1, 0...2)
        add(.exposureCompensation, shot.ev + (slide ? push : 0), 0, -6...6)
        if !slide { add(.printBrightness, Self.lift * push - Double(mark) / 4, 0, -3...3) }
        if let paper { look.printStock = paper }
        if let fog = shot.fog { look.leakKind = "wash"; look.leakAmount = Double(fog) }
        return look
    }

    /// What one stop of push is worth: in the enlarger's stops, and in contrast (−50…50).
    static let lift = 0.6, harder = 9.0
}
