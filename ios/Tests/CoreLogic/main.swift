//  Core logic tests (run with `ios/Tests/CoreLogic/run.sh`): the recipe's JSON stays readable across versions,
//  the curve interpolation holds at its edges, the HDR maths stays finite. Plain asserts, a line per failure.

import CoreGraphics
import CoreImage
import CoreLocation
import Foundation
import Metal
import simd

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0

func expect(_ ok: @autoclosure () throws -> Bool, _ what: String, line: Int = #line) {
    checks += 1
    let passed = (try? ok()) ?? false
    if !passed { failures += 1; print("FAIL line \(line): \(what)") }
}

func near(_ a: Double, _ b: Double, _ tol: Double = 1e-9) -> Bool { abs(a - b) <= tol }

func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.utf8))
}

func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

// MARK: - recipe JSON

/// The oldest recipe shape on record: the ten fields every version wrote, nothing optional, a partial params map.
let oldRecipeJSON = """
{"filmStock":"kodak_portra_400","printStock":"kodak_portra_endura","params":{"exposure_compensation_ev":0.5},
 "filmBorderEnabled":true,"overscanFormat":"auto","stripOrientation":"auto","dateBackEnabled":false,
 "dateBackStyle":"lcd","dateBackPlacement":"frame","dateBackCorner":"br"}
"""

func recipeTests() throws {
    // An old recipe decodes, every later field missing reads as off.
    let old = try decode(PhotoRecipe.self, oldRecipeJSON)
    expect(old.filmStock == "kodak_portra_400", "old recipe keeps its film")
    expect(old.adjustments == nil && old.sceneCurve == nil && old.localAdjustments == nil && old.watermarks == nil
           && old.noFilm == nil && old.hdr == nil && old.sceneBalance == nil && old.autoPlacement == nil,
           "fields an old recipe lacks decode as nil")
    expect(old.filmID == "kodak_portra_400", "filmID is the film when 无胶片 is absent")
    expect(!old.finishActive, "an old recipe has no finish pass")

    // Missing params are filled from the catalogue; the ones present are kept.
    let merged = old.normalizedParams
    expect(merged["exposure_compensation_ev"] == 0.5, "a saved param survives normalisation")
    for control in ParamCatalog.all where control.key != "exposure_compensation_ev" {
        expect(merged[control.key] == control.defaultValue, "missing param \(control.key) takes its default")
    }

    // A key a newer version wrote is ignored, not an error.
    let future = oldRecipeJSON.replacingOccurrences(of: "\"dateBackCorner\":\"br\"",
                                                    with: "\"dateBackCorner\":\"br\",\"someFutureField\":[1,2,3]")
    expect((try? decode(PhotoRecipe.self, future)) != nil, "an unknown key does not break decoding")

    // A fully set recipe round-trips unchanged.
    var full = PhotoRecipe.standard
    full.adjustments = Adjustments()
    full.paperGrade = "3"
    full.edgeText = "TEST"
    full.antihalationRemoved = true
    full.exposureMethod = "manual"
    full.lensFilter = "w8"
    full.filmFormatMM = 60
    var curve = CurveSet()
    curve.rgb.points = [CGPoint(x: 0, y: 0.05), CGPoint(x: 0.5, y: 0.6), CGPoint(x: 1, y: 0.95)]
    full.sceneCurve = curve
    full.leakKind = "band"; full.leakAmount = 2; full.leakEdge = 1; full.leakSeed = 42
    full.diffusionFamily = "black_pro_mist"; full.diffusionStrength = 0.25
    full.lensCharacter = LensCharacter.swirl.rawValue; full.lensAmount = 0.5
    full.hdr = true
    full.watermarks = [WatermarkPlacement(mark: UUID())]
    var local = LocalAdjustment(); local.kind = .subject; local.exposure = 0.7; local.inverted = true
    full.localAdjustments = [local]
    full.sceneBalance = [1.1, 1, 0.9]
    full.autoPlacement = true
    full.noFilm = false
    expect(try roundTrip(full) == full, "a fully set recipe round-trips")

    // A saved recipe (recipes.json) round-trips, and its roll names it.
    let saved = SavedRecipe(name: "测试", recipe: full)
    expect(try roundTrip(saved) == saved, "a saved recipe round-trips")
    expect(saved.roll == "recipe:" + saved.id.uuidString, "a saved recipe's roll id")

    // A layer kind this build does not know is refused rather than misread.
    let unknownKind = "{\"id\":\"\(UUID().uuidString)\",\"kind\":\"sky\"}"
    expect((try? decode(LocalAdjustment.self, unknownKind)) == nil, "an unknown local layer kind is refused")

    // A layer saved before parts existed reads as one part, its own shape; nothing new is written back for it.
    let oldText = "{\"id\":\"\(UUID().uuidString)\",\"kind\":\"radial\",\"x0\":0.5,\"y0\":0.15,\"x1\":0.5,\"y1\":0.55,\"cx\":0.4,\"cy\":0.5,\"rx\":0.3,\"ry\":0.3,\"feather\":0.5,\"inverted\":true,\"exposure\":1,\"contrast\":0,\"highlights\":0,\"shadows\":0,\"temperature\":0,\"tint\":0,\"saturation\":0}"
    let oldLayer = try decode(LocalAdjustment.self, oldText)
    expect(oldLayer.mask.count == 1 && oldLayer.mask[0].kind == .radial && oldLayer.mask[0].cx == 0.4 && oldLayer.mask[0].inverted,
           "an old layer is one radial part")
    let oldJSON = String(decoding: try JSONEncoder().encode(oldLayer), as: UTF8.self)
    expect(!oldJSON.contains("parts") && !oldJSON.contains("strokes") && !oldJSON.contains("lumLow"), "an old layer writes no new keys")

    // Parts: a brush with a stroke, minus a luminance range, round-trip; the shape's setter keeps only its kind's fields.
    var layered = LocalAdjustment(); layered.exposure = -0.5
    var brush = MaskPart(kind: .brush)
    brush.strokes = [BrushStroke(erase: false, radius: 0.05, hardness: 0.3, flow: 0.8, points: [0.1, 0.2, 0.3, 0.4])]
    var bright = MaskPart(kind: .luminance, combine: .subtract); bright.lumLow = 0.8
    layered.mask = [brush, bright]
    expect(try roundTrip(layered) == layered, "a layer with parts round-trips")
    expect(layered.kind == .brush && layered.strokes?.count == 1 && layered.lumLow == nil, "the shape is the brush, no range kept")
    expect(layered.mask[1].combine == .subtract && layered.mask[1].lumLow == 0.8, "the second part is the range, subtracted")
    layered.mask = [MaskPart(kind: .linear)]
    expect(layered.parts == nil && layered.strokes == nil, "one part again leaves no parts or strokes")

    // The product forms.
    expect(near(MaskPart.join(0.5, 0.5, .add), 0.75) && near(MaskPart.join(0.5, 0.5, .subtract), 0.25)
           && near(MaskPart.join(0.5, 0.5, .intersect), 0.25) && near(MaskPart.join(0, 0.6, .add), 0.6), "parts join")
    // ~20 overlapping dabs build to the flow.
    let s = BrushStroke(flow: 0.6)
    expect(near(1 - pow(1 - s.dabAlpha, 20), 0.6, 1e-9), "20 dabs make the flow")

    // A layer's offsets add to the whole picture's, held to each control's range.
    var hot = LocalAdjustment(); hot.exposure = 3; hot.contrast = 50
    var base = Adjustments(); base.exposure = 4; base.contrast = 80
    let added = base.adding(hot)
    expect(added.exposure == 5 && added.contrast == 100 && added.enabled, "local offsets clamp at the range ends")
}

func paramValueTests() throws {
    // Each case survives JSON, including numbers that look like booleans.
    for v: ParamValue in [.number(0), .number(1), .number(-2.5), .bool(true), .bool(false), .string("auto"), .string("")] {
        expect(try roundTrip(v) == v, "ParamValue \(v) round-trips")
    }
    expect(try decode([String: ParamValue].self, "{\"a\":1.5,\"b\":true,\"c\":\"x\"}")
           == ["a": .number(1.5), "b": .bool(true), "c": .string("x")], "ParamValue reads plain JSON values")
}

func wireTests() {
    // `scene_curve`: "" for none or identity, otherwise five rows of 129 samples in 0…1.
    expect(PhotoRecipe.sceneCurveWire(nil) == "", "no curve sends an empty scene_curve")
    expect(PhotoRecipe.sceneCurveWire(CurveSet()) == "", "an identity curve sends an empty scene_curve")
    var c = CurveSet()
    c.red.points = [CGPoint(x: 0, y: 0.2), CGPoint(x: 1, y: 1)]
    let values = PhotoRecipe.sceneCurveWire(c).split(separator: ",").compactMap { Double($0) }
    expect(values.count == 5 * 129, "scene_curve has 5 × 129 samples (got \(values.count))")
    expect(values.allSatisfy { $0 >= 0 && $0 <= 1 }, "scene_curve samples stay in 0…1")

    // The engine delta of an old recipe carries the keys sent always, and is the same on every call.
    let old = try! decode(PhotoRecipe.self, oldRecipeJSON)
    let stamp = PhotoStamp(day: Date(timeIntervalSince1970: 1_800_000_000))
    let a = old.engineDelta(filmName: "Portra 400", imageAspect: 1.5, stamp: stamp)
    let b = old.engineDelta(filmName: "Portra 400", imageAspect: 1.5, stamp: stamp)
    expect(a == b, "engineDelta is deterministic")
    for key in ["auto_exposure", "scene_curve", "leak_kind", "leak_edge", "camera_filter", "overscan_active",
                "film_format_mm", "print_exposure", "date_imprint_active", "lens_aberrations_active"] {
        expect(a[key] != nil, "engineDelta sends \(key)")
    }
    expect(a["overscan_active"] == .bool(true), "the film edge reaches the wire")
    expect(a["leak_kind"] == .string("off"), "no leak is sent as off")
    let pe = a["print_exposure"]?.doubleValue ?? .nan
    expect(pe.isFinite && pe > 0, "print_exposure is a positive number")

    // The date back: the photograph's own day and exposure unless written by hand; a pair's holes each their own day.
    let noon = { (y: Int, m: Int, d: Int) in Calendar(identifier: .gregorian).date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    let own = PhotoStamp(day: noon(2019, 7, 4), secondDay: noon(2020, 11, 30), data: PhotoStamp.line(shutter: 1 / 121.0, aperture: 1.78, iso: 80, focal: 24))
    expect(own.data == "1/121  F1.8  ISO 80  24mm", "the data line from EXIF (got \(own.data))")
    expect(PhotoStamp.line(shutter: 2, aperture: 11, iso: nil, focal: nil) == "2s  F11", "a long exposure's data line")
    expect(PhotoStamp.line(shutter: nil, aperture: nil, iso: nil, focal: nil) == "", "no EXIF, no data line")
    var dated = old; dated.dateBackEnabled = true; dated.filmBorderEnabled = false; dated.overscanFormat = "auto"
    var wire = dated.engineDelta(filmName: "Portra 400", imageAspect: 65.0 / 24, stamp: own)
    expect(wire["date_imprint_active"] == .bool(true) && wire["date_imprint_text"] == .string("'19 7 4"), "a bare panorama takes its own date")
    expect(wire["date_imprint_text_b"] == nil, "only a pair sends a second date")
    expect(wire["date_imprint_size"] == .number(1) && wire["date_imprint_ev"] == .number(5.5), "a date nothing was changed on prints as it did")
    var styled = dated; styled.dateOrder = "us"; styled.dateSize = 2; styled.dateLight = -1.5
    let own2 = styled.engineDelta(filmName: "Portra 400", imageAspect: 65.0 / 24, stamp: own)
    expect(own2["date_imprint_text"] == .string("7 4 '19") && own2["date_imprint_size"] == .number(2) && own2["date_imprint_ev"] == .number(4), "month first, larger, dimmer")
    styled.dateOrder = "europe"; styled.dateLight = 9
    let own3 = styled.engineDelta(filmName: "Portra 400", imageAspect: 65.0 / 24, stamp: own)
    expect(own3["date_imprint_text"] == .string("4 7 '19") && own3["date_imprint_ev"] == .number(8), "day first; the light as far as the engine takes it")
    styled.filmBorderEnabled = true; styled.overscanFormat = "135_half"; styled.shootingData = "1/125"
    expect(styled.engineDelta(filmName: "Portra 400", imageAspect: 0.75, stamp: own)["date_imprint_size"] == .number(1), "between half frames there is room for 1x only")
    dated.filmBorderEnabled = true
    expect(dated.engineDelta(filmName: "Portra 400", imageAspect: 65.0 / 24, stamp: own)["date_imprint_active"] == .bool(false), "no date on XPan film")
    dated.filmBorderEnabled = false
    wire = dated.engineDelta(filmName: "Portra 400", imageAspect: 37.0 / 24, pair: true, stamp: own)
    expect(wire["date_imprint_text_b"] == .string("'20 11 30"), "a pair's second hole has its own date")
    expect(wire["overscan_pair"] == .bool(true) && wire["overscan_format"] == .string("135_half"), "a bare pair says it is one")
    dated.filmBorderEnabled = true
    wire = dated.engineDelta(filmName: "Portra 400", imageAspect: 37.0 / 24, pair: true, stamp: own)
    expect(wire["date_imprint_active"] == .bool(true), "and has its dates on the film too")
    dated.overscanFormat = "135_half"; dated.filmBorderEnabled = false
    wire = dated.engineDelta(filmName: "Portra 400", imageAspect: 1.5, stamp: own)
    expect(wire["overscan_format"] == .string("135"), "a gate left from a film edge does not turn the bare picture's date")
    dated.dateStamp = noon(1998, 12, 25); dated.shootingData = ""
    wire = dated.engineDelta(filmName: "Portra 400", imageAspect: 1.5, stamp: own)
    expect(wire["date_imprint_text"] == .string("'98 12 25") && wire["date_imprint_data_text"] == .string(""), "what is written by hand wins")
    expect(try! roundTrip(dated) == dated, "a hand-written date survives JSON")
    expect(dated.look.dateStamp == nil && dated.look.shootingData == nil, "a copied look leaves the date behind")
    expect(old.keepingOwn(of: dated).dateStamp == dated.dateStamp, "a pasted look keeps the photo's own date")

    // 颗粒 1 is the film's own grain (the Mac's), clamped to the wire's 0…2.
    var trix = old; trix.filmStock = "kodak_tri_x_400"; trix.params[FilmParam.grainAmount.key] = nil
    let tg = trix.engineDelta(filmName: "Tri-X", imageAspect: 1.5, stamp: stamp)["grain_amount"]?.doubleValue ?? .nan
    expect(abs(tg - 1.7) < 1e-9, "Tri-X at 颗粒 1 sends its own 1.7 (got \(tg))")
    trix.params[FilmParam.grainAmount.key] = 2
    let tg2 = trix.engineDelta(filmName: "Tri-X", imageAspect: 1.5, stamp: stamp)["grain_amount"]?.doubleValue ?? .nan
    expect(tg2 == 2, "grain_amount is clamped to 2 (got \(tg2))")
    let papers = ["kodak_gold_200": "kodak_supra_endura", "kodak_ektar_100": "kodak_supra_endura",
                  "kodak_ultramax_400": "kodak_ultra_endura", "kodak_portra_400": "kodak_portra_endura"]
    for (film, paper) in papers {
        expect(StockCatalog.recommendedPapers(for: film).first == paper, "\(film) prints on \(paper) first, as on the Mac")
    }
    // The edge's words: one gauge known and the other not, and a recipe on the unknown one prints nothing, typed words or not.
    expect(EdgeWords.of("fujifilm_velvia_50", name: "Fujifilm Velvia 50", on120: true) == "FUJI RVP", "Velvia 50 prints FUJI RVP")
    expect(EdgeWords.of("fujifilm_neopan_400", name: "Fujifilm Neopan 400", on120: false) == nil, "Neopan 400 has no known print on 135")
    var neopan = old; neopan.filmStock = "fujifilm_neopan_400"; neopan.filmBorderEnabled = true; neopan.edgeText = "MINE"
    for (gate, words) in [("135", ""), ("120_6x7", "MINE")] {
        neopan.overscanFormat = gate
        let sent = neopan.engineDelta(filmName: "Neopan 400", imageAspect: 1.24, stamp: stamp)["overscan_edge_text"]
        expect(sent == .string(words), "Neopan 400 on \(gate) sends \(words) (got \(String(describing: sent)))")
    }
}

// MARK: - curves

func curveTests() throws {
    let identity = Curve.identity
    for i in 0...100 {
        let x = CGFloat(i) / 100
        expect(abs(identity.evaluate(x) - x) < 1e-9, "the identity curve returns x at \(x)")
    }
    // Outside 0…1 the curve is flat at its ends.
    var c = Curve()
    c.points = [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.9, y: 0.8)]
    expect(c.evaluate(-5) == 0.2 && c.evaluate(0) == 0.2, "below the first point: its y")
    expect(c.evaluate(5) == 0.8 && c.evaluate(1) == 0.8, "above the last point: its y")

    // Monotone points give a monotone curve (Fritsch–Carlson), never outside 0…1.
    var s = Curve()
    s.points = [CGPoint(x: 0, y: 0), CGPoint(x: 0.25, y: 0.1), CGPoint(x: 0.5, y: 0.5),
                CGPoint(x: 0.75, y: 0.9), CGPoint(x: 1, y: 1)]
    var last: CGFloat = -1
    for i in 0...1000 {
        let y = s.evaluate(CGFloat(i) / 1000)
        expect(y >= last - 1e-12, "monotone points stay monotone at \(i)")
        expect(y >= 0 && y <= 1, "the curve stays in 0…1 at \(i)")
        last = y
    }

    // A steep curve that overshoots in a plain cubic is still held to 0…1.
    var steep = Curve()
    steep.points = [CGPoint(x: 0, y: 0), CGPoint(x: 0.05, y: 0.95), CGPoint(x: 1, y: 1)]
    expect((0...200).allSatisfy { let y = steep.evaluate(CGFloat($0) / 200); return y >= 0 && y <= 1 },
           "a steep curve is clamped to 0…1")

    // Two points at the same x and a lone point: finite answers, no division by zero.
    var twin = Curve()
    twin.points = [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.2), CGPoint(x: 0.5, y: 0.8), CGPoint(x: 1, y: 1)]
    expect((0...100).allSatisfy { twin.evaluate(CGFloat($0) / 100).isFinite }, "coincident x gives finite values")
    var lone = Curve()
    lone.points = [CGPoint(x: 0.5, y: 0.5)]
    expect(lone.evaluate(0.3) == 0.3, "a curve with fewer than two points is the identity")

    // Tables: ends exact, the asked size.
    expect(identity.table(size: 2) == [0, 1], "a two-entry identity table")
    let t = s.table()
    expect(t.count == Curve.tableSize && t.first == 0 && t.last == 1, "a full table keeps the ends")

    // A curve set written by the desktop (no parametric key) decodes as neutral parametric curves.
    let desktop = try decode(CurveSet.self, """
    {"rgb":{"points":[[0,0],[0.5,0.6],[1,1]]},"luma":{"points":[[0,0],[1,1]]},
     "red":{"points":[[0,0],[1,1]]},"green":{"points":[[0,0],[1,1]]},"blue":{"points":[[0,0],[1,1]]}}
    """)
    expect(desktop.parametric.isNeutral, "a desktop curve set has neutral parametric curves")
    expect(!desktop.isIdentity && desktop.rgb.points.count == 3, "a desktop curve set keeps its points")
    expect(try roundTrip(desktop) == desktop, "a curve set round-trips")
    expect(CurveSet().tables().count == CurveChannel.allCases.count * Curve.tableSize, "tables() is 5 × 256")
}

// MARK: - HDR

func hdrTests() throws {
    // The transfer and its inverse agree, both signs, past 1.
    for i in -40...80 {
        let v = Double(i) / 20
        expect(near(HDRMath.encode(HDRMath.decode(v)), v, 1e-9), "encode(decode(\(v))) == \(v)")
    }
    expect(HDRMath.decode(0) == 0 && near(HDRMath.decode(1), 1, 1e-12), "decode fixes 0 and 1")
    expect(near(HDRMath.luminance(1, 1, 1), 1, 1e-6), "white has luminance 1")

    // Half floats.
    expect(HDRMath.half(0x3C00) == 1, "half 1.0")
    expect(HDRMath.half(0x0000) == 0 && HDRMath.half(0x8000) == 0, "half ±0")
    expect(HDRMath.half(0xC000) == -2, "half −2")
    expect(HDRMath.half(0x7BFF) == 65504, "the largest half")
    expect(HDRMath.half(0x0001) == 0x1p-24, "the smallest subnormal half")
    expect(HDRMath.half(0x7C00) == .infinity && HDRMath.half(0xFC00) == -.infinity, "half ±infinity")
    expect(HDRMath.half(0x7E00).isNaN, "half NaN")

    // A valid curve: gain 1 at the bottom of the domain rising to the headroom at the top.
    let headroom = 4.0
    let ramp = (0..<HDRGainCurve.count).map { log2(headroom) * Double($0) / Double(HDRGainCurve.count - 1) }
    let curve = HDRGainCurve(name: "ramp", headroom: headroom, log2Gain: ramp)
    expect((try? curve.validate()) != nil, "a ramp in 0…log2 H is valid")
    var previous = 0.0
    for i in -300...20 {
        let g = curve.gain(y: exp2(Double(i) / 20))
        expect(g.isFinite && g >= 1 - 1e-6 && g <= headroom + 1e-6, "gain stays in 1…H at 2^\(Double(i) / 20)")
        expect(g >= previous - 1e-9, "gain rises with brightness at 2^\(Double(i) / 20)")
        previous = g
    }
    for y in [0, -1, 1e-300, 1e300, .infinity, .nan] as [Double] {
        let g = curve.gain(y: y)
        expect(g.isFinite && g >= 1 - 1e-6 && g <= headroom + 1e-6, "gain is finite and bounded at y = \(y)")
    }

    // Refused, not mended.
    func invalid(_ c: HDRGainCurve) -> Bool { (try? c.validate()) == nil }
    expect(invalid(HDRGainCurve(name: "short", headroom: 4, log2Gain: [0, 1])), "a short curve is refused")
    expect(invalid(HDRGainCurve(name: "h<1", headroom: 0.5, log2Gain: ramp)), "headroom below 1 is refused")
    expect(invalid(HDRGainCurve(name: "over", headroom: 2, log2Gain: ramp)), "gain above log2 H is refused")
    var nan = ramp; nan[10] = .nan
    expect(invalid(HDRGainCurve(name: "nan", headroom: 4, log2Gain: nan)), "a NaN gain is refused")
    expect(invalid(HDRGainCurve(name: "dom", domainLog2Y: [0, -1], headroom: 4, log2Gain: ramp)), "a reversed domain is refused")

    // JSON in the research's snake-case shape; the domain defaults when absent; a bad curve fails to decode.
    let json = "{\"name\":\"x\",\"headroom\":4,\"log2_gain\":[\(ramp.map { String($0) }.joined(separator: ","))]}"
    let read = try decode(HDRGainCurve.self, json)
    expect(read.domainLog2Y == [-12, 0] && read.log2Gain.count == HDRGainCurve.count, "a curve without a domain gets [-12, 0]")
    expect(try roundTrip(read) == read, "a gain curve round-trips")
    expect((try? decode(HDRGainCurve.self, "{\"name\":\"x\",\"headroom\":4,\"log2_gain\":[0,1]}")) == nil,
           "decoding validates")
}

// MARK: - viewfinder calibration

func viewfinderTests() {
    // sRGB 0.4614 = linear 0.18: grey stays grey at the anchor.
    let grey = ViewfinderCalibration.scene((0.4614, 0.4614, 0.4614))
    expect(near(Double(grey.0), 0.18, 0.003) && near(Double(grey.1), 0.18, 0.003) && near(Double(grey.2), 0.18, 0.003),
           "18 % grey maps to 18 % grey")
    let black = ViewfinderCalibration.scene((0, 0, 0))
    expect(black.0 == 0 && black.1 == 0 && black.2 == 0, "black stays black")
    // A saturated colour comes out less saturated (chromaByTone) and never negative.
    let red = ViewfinderCalibration.scene((0.8, 0.2, 0.2))
    let y = 0.288 * red.0 + 0.712 * red.1
    expect(red.0 / y < 3 && red.1 >= 0 && red.2 >= 0, "colour pulled toward grey")
    var last: Float = -.infinity, monotonic = true
    for i in 1...100 { let v = ViewfinderCalibration.scene((Float(i) / 100, Float(i) / 100, Float(i) / 100)).1; if v <= last { monotonic = false }; last = v }
    expect(monotonic, "tone rises with the input")
    // The meter: a frame all at video 18 % grey (luma 118) needs nothing; a white wall is brought down; 相机 / 手动 do not meter.
    var greyLevels = [Int](repeating: 0, count: 256); greyLevels[118] = 1000
    expect(abs(ViewfinderCalibration.meterEV(counts: greyLevels, method: "balanced") ?? 9) < 0.1, "grey frame meters ~0 EV")
    var wall = [Int](repeating: 0, count: 256); wall[210] = 900; wall[60] = 100
    let down = ViewfinderCalibration.meterEV(counts: wall, method: "protect_highlights") ?? 0
    expect(down < -0.8 && down >= (ViewfinderCalibration.meterEV(counts: wall, method: "balanced") ?? 0) - 3, "a white wall meters down")
    expect(ViewfinderCalibration.meterEV(counts: wall, method: "camera") == nil
           && ViewfinderCalibration.meterEV(counts: wall, method: "manual") == nil, "相机 and 手动 do not meter")
}

// MARK: - 选择性复制

func recipeGroupTests() {
    var source = PhotoRecipe.standard
    source.filmStock = "kodak_tri_x_400"; source.printStock = "ilford_multigrade_iv_rc"
    source.params[FilmParam.exposureCompensation.key] = 1.5
    source.params[FilmParam.printBrightness.key] = -0.5
    source.params[FilmParam.grainAmount.key] = 1.8
    source.filmBorderEnabled = true
    source.hdr = true
    var target = PhotoRecipe.standard
    target.filmStock = "kodak_portra_400"
    target.params[FilmParam.exposureCompensation.key] = -1
    target.watermarks = []

    let film = RecipeGroup.merge(source, onto: target, groups: [.film])
    expect(film.filmStock == source.filmStock && film.printStock == source.printStock, "film group takes film and paper")
    expect(film.params[FilmParam.exposureCompensation.key] == -1, "film group leaves the exposure")
    expect(film.filmBorderEnabled == target.filmBorderEnabled && film.hdr == target.hdr, "film group leaves the edge and HDR")

    let parts = RecipeGroup.merge(source, onto: target, groups: [.exposure, .effects])
    expect(parts.filmStock == target.filmStock, "no film group keeps the target's film")
    expect(parts.params[FilmParam.exposureCompensation.key] == 1.5, "exposure group takes the compensation")
    expect(parts.params[FilmParam.grainAmount.key] == 1.8, "effects group takes the grain")
    expect(parts.params[FilmParam.printBrightness.key] == target.params[FilmParam.printBrightness.key], "no enlarger group keeps the print")

    let byDefault = RecipeGroup.merge(source, onto: target, groups: RecipeGroup.defaultSelection)
    expect(!byDefault.filmBorderEnabled && byDefault.watermarks == [], "default leaves the film edge and watermarks")
    expect(byDefault.hdr == true && byDefault.filmStock == source.filmStock, "default takes HDR and film")
    expect(RecipeGroup.merge(source, onto: target, groups: Set(RecipeGroup.allCases)) == source, "every group is the whole look")
    var warmer = target
    warmer.params[FilmParam.grainAmount.key] = 0.4
    expect(RecipeGroup.changed(from: target, to: warmer) == [.effects], "a grain change is an effects step")
    expect(RecipeGroup.changed(from: target, to: target).isEmpty, "no change, no parts")
}

// MARK: - run

for (name, run) in [("recipe", recipeTests), ("params", paramValueTests), ("curves", curveTests), ("hdr", hdrTests)] as [(String, () throws -> Void)] {
    do { try run() } catch { failures += 1; print("FAIL \(name): threw \(error)") }
}
wireTests()
viewfinderTests()
recipeGroupTests()

// The 自动 gate: only shapes that give themselves away leave 35 mm.
func gateTests() {
    func auto(_ aspect: CGFloat?) -> String { FilmGateCatalog.resolve(selection: "auto", imageAspect: aspect).id }
    expect(auto(1.5) == "135", "3:2 is 35 mm")
    expect(auto(2.0 / 3.0) == "135", "a portrait 2:3 is 35 mm too")
    expect(auto(4.0 / 3.0) == "135", "4:3 stays 35 mm")
    expect(auto(nil) == "135" && auto(0) == "135" && auto(.nan) == "135", "no shape is 35 mm")
    expect(auto(1) == "120_6x6", "square is 6x6")
    expect(auto(37.0 / 24.0) == "135", "a photo cropped to a pair's shape is still one photo")
    func pair(_ selection: String, _ aspect: CGFloat) -> String {
        FilmGateCatalog.resolve(selection: selection, imageAspect: aspect, pair: true).id
    }
    expect(pair("auto", 37.0 / 24.0) == "135_half_pair" && pair("auto", 24.0 / 37.0) == "135_half_pair", "a pair is the pair's gate")
    expect(pair("auto", 1.3) == "135" && pair("120_6x7", 37.0 / 24.0) == "120_6x7", "a pair cropped, or its gate chosen, is not")
    expect(FilmGateCatalog.resolve(selection: "135_half_pair", imageAspect: 1.5).id == "135", "a pair's look pasted on one photo")
    expect(auto(65.0 / 24.0) == "135_xpan", "65:24 is XPan")
    expect(auto(3.0) == "120_6x17", "3:1 is 6x17")
    expect(FilmGateCatalog.resolve(selection: "120_6x7", imageAspect: 1.5).id == "120_6x7", "a chosen gate wins")
    let g = FilmGateCatalog.gate(id: "135")!
    expect(near(Double(FilmStripOrientation.automatic.targetAspect(for: g, sourceAspect: 0.7)), Double(1 / g.aspect)), "auto turns with a portrait")
    expect(near(Double(FilmStripOrientation.vertical.targetAspect(for: g, sourceAspect: 1.5)), Double(1 / g.aspect)), "vertical is upright")
    expect(near(Double(FilmStripOrientation.horizontal.targetAspect(for: g, sourceAspect: 0.7)), Double(g.aspect)), "horizontal lies down")
}
gateTests()

// 3D LUTs (upstream 2.5.0): a .cube read as hostile input, and the LUT variant of the Layer 2 kernel on this Mac's GPU.
func lutTests() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spektra-lut-test", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    func cube(_ name: String, _ text: String) throws -> URL {
        let url = dir.appendingPathComponent(name); try text.write(to: url, atomically: true, encoding: .utf8); return url
    }
    func rows(_ n: Int, _ f: (Double, Double, Double) -> (Double, Double, Double)) -> String {
        var s = "TITLE \"t\"\r\n# comment\nLUT_3D_SIZE \(n)\n"
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let o = f(Double(r) / Double(n - 1), Double(g) / Double(n - 1), Double(b) / Double(n - 1))
            s += "\(o.0) \(o.1) \(o.2)\n"
        } } }
        return s
    }
    let identity = try CubeParser.parse(contentsOf: try cube("id.cube", rows(17) { ($0, $1, $2) }))
    let invert = try CubeParser.parse(contentsOf: try cube("inv.cube", rows(9) { (1 - $0, 1 - $1, 1 - $2) }))
    expect(identity.size == 17 && invert.size == 9, "cube sizes read")
    expect(CubeLUT.read(identity.normalisedBytes, expecting: identity.id) == identity, "the managed copy reads back")
    expect((try? CubeParser.parse(contentsOf: try cube("short.cube", "LUT_3D_SIZE 2\n0 0 0\n"))) == nil, "an incomplete table is refused")
    expect((try? CubeParser.parse(contentsOf: try cube("1d.cube", "LUT_1D_SIZE 2\n0 0 0\n1 1 1\n"))) == nil, "a 1D table is refused")
    expect((try? CubeParser.parse(contentsOf: try cube("nan.cube", rows(2) { _, _, _ in (.nan, 0, 0) }))) == nil, "NaN is refused")

    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { print("lut: no GPU, skipped"); return }
    let library = try Layer2Kernel.library(device, lut: true)
    let pipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "spkLayer2")!)
    let curves = CurveSet().tables()
    func run(_ table: CubeLUT, _ encoding: LUTEncoding, _ px: [UInt16]) -> [UInt16] {
        let registry = LUTRegistry()
        let id = registry.register(table, encoding: encoding)
        var a = Adjustments(); a.lut = LUTReference(id: id, name: "t")
        let pass = Layer2LUTPass.resolve(a, device: device, registry: registry, cache: LUTTableCache())!
        let buf = device.makeBuffer(bytes: px, length: px.count * 2, options: .storageModeShared)!
        let cb = device.makeBuffer(bytes: curves, length: curves.count * 4, options: .storageModeShared)!
        var u = Adjustments().uniforms()
        struct Size { var width: UInt32; var height: UInt32; var stride: UInt32; var applies: UInt32 }
        var size = Size(width: UInt32(px.count / 4), height: 1, stride: 1, applies: 1)
        let commands = queue.makeCommandBuffer()!, e = commands.makeComputeCommandEncoder()!
        e.setComputePipelineState(pipeline)
        e.setBuffer(buf, offset: 0, index: 0); e.setBuffer(buf, offset: 0, index: 1)
        e.setBytes(&u, length: MemoryLayout<Layer2Uniforms>.stride, index: 2)
        e.setBuffer(cb, offset: 0, index: 3)
        e.setBytes(&size, length: MemoryLayout<Size>.stride, index: 4)
        pass.bind(e, at: 14)
        e.dispatchThreads(MTLSize(width: px.count / 4, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        e.endEncoding(); commands.commit(); commands.waitUntilCompleted()
        return Array(UnsafeBufferPointer(start: buf.contents().assumingMemoryBound(to: UInt16.self), count: px.count))
    }
    let px: [UInt16] = [0, 0, 0, 0, 65535, 65535, 65535, 0, 30000, 12000, 50000, 0, 65535, 0, 0, 0]
    for e in LUTEncoding.allCases {
        let out = run(identity, e, px)
        let worst = zip(out, px).enumerated().filter { $0.offset % 4 != 3 }.map { abs(Int($0.element.0) - Int($0.element.1)) }.max() ?? 0
        expect(worst <= 40, "an identity LUT leaves the picture (\(e.rawValue), worst \(worst) of 65535)")
    }
    let inv = run(invert, .displayP3, px)
    expect(inv[0] > 65000 && inv[4] < 500 && abs(Int(inv[8]) - (65535 - 30000)) < 300, "an inverting LUT inverts (Display P3)")
}
try lutTests()

// 底片 watermarks: a placement saved before the field reads as 成片; one on the film keeps its stage.
func watermarkStageTests() throws {
    let old = try decode(WatermarkPlacement.self, #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","mark":"6F9619FF-8B86-D011-B42D-00C04FC964FE","anchor":"br","dx":0.2,"dy":0.1,"size":0.3,"rotation":0,"opacity":1}"#)
    expect(old.stage == nil && !old.onFilm, "an old placement is 成片")
    var film = WatermarkPlacement(mark: UUID()); film.stage = "film"
    expect(try roundTrip(film).onFilm, "a 底片 placement keeps its stage")
}
try watermarkStageTests()

// 局部 › 天空: blue and white sky from the top in, not the grass, not a white wall below the horizon.
func skyTests() {
    let w = 200, h = 150
    var px = [UInt8](repeating: 255, count: w * h * 4)
    func put(_ x: Int, _ y: Int, _ c: (Double, Double, Double)) {
        let i = (y * w + x) * 4; px[i] = UInt8(c.0 * 255); px[i + 1] = UInt8(c.1 * 255); px[i + 2] = UInt8(c.2 * 255)
    }
    for y in 0..<h { for x in 0..<w {
        if y < 60 { put(x, y, x < 120 ? (0.45 + Double(y) / 600, 0.65, 0.95) : (0.85, 0.86, 0.88)) }   // blue, then overcast
        else if y >= 100, x >= 80, x < 140 { put(x, y, (0.92, 0.92, 0.92)) }                          // a white wall
        else { put(x, y, (0.25, 0.5, 0.15)) }                                                         // grass
    } }
    let m = SkyMask.find(rgba: px, width: w, height: h)
    func mean(_ ys: Range<Int>, _ xs: Range<Int>) -> Float {
        var s: Float = 0; for y in ys { for x in xs { s += m[y * w + x] } }; return s / Float(ys.count * xs.count)
    }
    expect(mean(5..<50, 5..<110) > 0.95, "blue sky is sky (\(mean(5..<50, 5..<110)))")
    expect(mean(5..<50, 130..<195) > 0.95, "white overcast sky is sky")
    expect(mean(75..<95, 5..<195) < 0.05, "grass is not sky")
    expect(mean(110..<145, 90..<130) < 0.05, "a white wall below the horizon is not sky")
}
skyTests()

// 修复: a dark speck on a smooth ramp is healed back to the ramp; an old recipe without repairs still reads.
func repairTests() throws {
    let w = 120, h = 80
    var px = [Float](repeating: 0, count: w * h * 3)
    func ramp(_ x: Int, _ y: Int) -> Float { 0.2 + 0.3 * Float(x) / Float(w) + 0.05 * Float(y) / Float(h) }
    for y in 0..<h { for x in 0..<w { for c in 0..<3 { px[(y * w + x) * 3 + c] = ramp(x, y) } } }
    for y in 38...42 { for x in 58...62 { for c in 0..<3 { px[(y * w + x) * 3 + c] = 0.01 } } }   // the speck
    let spot = RepairSpot(centre: MaskPoint(60.5 / Double(w), 40.5 / Double(h)), radius: 5.0 / Double(w))
    let ask = Repairs.ask([spot], width: w, height: h)
    px.withUnsafeMutableBufferPointer { _ = RepairPass.heal(ask, into: $0.baseAddress!, width: w, height: h, channels: 3) }
    var worst: Float = 0
    for y in 36...44 { for x in 56...64 { worst = max(worst, abs(px[(y * w + x) * 3] - ramp(x, y)) / ramp(x, y)) } }
    expect(worst < 0.03, "the speck is healed into the ramp (worst \(worst))")
    var r = try decode(PhotoRecipe.self, oldRecipeJSON); r.repairs = [spot]
    expect(try roundTrip(r).repairs == [spot], "repairs survive the recipe JSON")
    expect(try decode(PhotoRecipe.self, oldRecipeJSON).repairs == nil, "an old recipe has no repairs")
    let old = #"{"id":"6B1B1F6E-7A52-4C8D-9D1C-0E0F6B2F1A11","centre":{"x":0.25,"y":0.5},"radius":0.01,"shift":{"dx":0.02,"dy":-0.01}}"#
    let was = try decode(RepairSpot.self, old)
    expect(was.points == [MaskPoint(0.25, 0.5)] && was.clone == nil && RepairPass.Repair(was).mode == .heal, "a repair saved by 2.2.4 is a heal of one disc")
    let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(was)) as? [String: Any]
    expect(Set(written?.keys.map { $0 } ?? []) == ["id", "centre", "radius", "shift"], "and is written as it was")

    // 仿制: the donor's own values at a whole-pixel shift, a soft edge, an opacity, and nothing where the donor is off the photo.
    func checker(_ x: Int, _ y: Int, _ c: Int) -> Float { 0.1 + 0.8 * Float((x * 7 + y * 13 + c * 5) % 17) / 17 }
    func frame() -> [Float] { (0..<(w * h * 3)).map { checker($0 / 3 % w, $0 / 3 / w, $0 % 3) } }
    func laid(_ spots: [RepairSpot], on px: [Float]) -> [Float] {
        var out = px
        out.withUnsafeMutableBufferPointer { _ = RepairPass.heal(Repairs.ask(spots, width: w, height: h), into: $0.baseAddress!, width: w, height: h, channels: 3) }
        return out
    }
    var clone = RepairSpot(centre: MaskPoint(60.5 / Double(w), 40.5 / Double(h)), radius: 6.0 / Double(w), shift: RepairShift(-20.0 / Double(w), 9.0 / Double(w)), clone: true, feather: 0)
    let before = frame(), copied = laid([clone], on: before)
    expect((57...63).allSatisfy { x in (0..<3).allSatisfy { copied[(40 * w + x) * 3 + $0] == checker(x - 20, 49, $0) } }, "a clone is its donor's own pixels")
    expect(copied[(40 * w + 75) * 3] == before[(40 * w + 75) * 3], "and nothing outside it")
    clone.opacity = 0.5
    let half = laid([clone], on: before)[(40 * w + 60) * 3]
    expect(near(Double(half), Double(checker(40, 49, 0) + checker(60, 40, 0)) / 2, 1e-5), "half its opacity, half of each")
    clone.opacity = nil; clone.shift = RepairShift(-58.0 / Double(w), 0)
    expect(laid([clone], on: before) == before, "a donor off the photo copies nothing")
    expect(!Repairs.fits(clone, clone.shift!, PixelSize(width: w, height: h)), "and is not offered")
    let beside = Repairs.beside(clone, PixelSize(width: w, height: h))
    expect(beside.map { Repairs.fits(clone, $0, PixelSize(width: w, height: h)) } == true, "one beside it is")

    // 笔画: a scratch along a bent line healed into the ramp.
    var scratched = [Float](repeating: 0, count: w * h * 3)
    let bend = [MaskPoint(20.0 / 120, 20.0 / 80), MaskPoint(60.0 / 120, 30.0 / 80), MaskPoint(100.0 / 120, 22.0 / 80)]
    let band = RepairSpot(centre: bend[0], radius: 3.5 / 120, along: Array(bend.dropFirst()))
    let shape = RepairShape(points: bend.map { CGPoint(x: $0.x * 120, y: $0.y * 80) }, radius: 3.5)
    for y in 0..<h { for x in 0..<w { for c in 0..<3 {
        scratched[(y * w + x) * 3 + c] = shape.distance(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) < 1.5 ? 0.9 : ramp(x, y)
    } } }
    let mended = laid([band], on: scratched)
    var off: Float = 0
    for y in 0..<h { for x in 0..<w { off = max(off, abs(mended[(y * w + x) * 3] - ramp(x, y)) / ramp(x, y)) } }
    expect(off < 0.03, "a scratch is healed along its line (worst \(off))")
    expect(try roundTrip(band) == band, "a band survives its JSON")
    expect(Repairs.thinned((0..<500).map { MaskPoint(Double($0), 0) }).count == 64, "a long stroke keeps 64 points")
}

// 自动找灰尘: the specks on a plain sky are found where they are, nothing on a clean one, a hand's own repair is left alone.
func dustTests() throws {
    let w = 1000, h = 700
    func sky(_ specks: [(Int, Int, Int)]) -> DecodedFrame {
        var px = [Float](repeating: 0, count: w * h * 3), seed: UInt32 = 7
        for i in 0..<w * h {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let (x, y) = (i % w, i / w), noise = Float(seed >> 16) / 65_535 * 0.02 - 0.01
            let under = specks.contains { hypot(Double(x - $0.0), Double(y - $0.1)) <= Double($0.2) }
            for c in 0..<3 { px[i * 3 + c] = (0.3 + 0.2 * Float(y) / Float(h)) * (1 + noise) * (under ? 0.55 : 1) }
        }
        return DecodedFrame(pixels: FloatRGBPixels(px), width: w, height: h)
    }
    let specks = [(200, 150, 3), (640, 90, 4), (810, 500, 2), (420, 610, 3)], source = PixelSize(width: w * 4, height: h * 4)
    let frame = sky(specks), all = Repairs.search(frame, scratches: false, kept: [], room: 200, sensitivity: 50, source: source)
    func at(_ s: RepairSpot, _ p: (Int, Int, Int)) -> Bool { hypot(s.centre.x * Double(w) - Double(p.0), s.centre.y * Double(h) - Double(p.1)) < 2 }
    expect(all.spots.count == specks.count && specks.allSatisfy { p in all.spots.contains { at($0, p) } } && !all.more, "every speck is found, and only those (\(all.spots.count))")
    expect(all.spots.allSatisfy { $0.found == true && $0.shift != nil && $0.radius * Double(w) >= 3 }, "each covered from a place beside it")
    expect(Repairs.search(sky([]), scratches: false, kept: [], room: 200, sensitivity: 50, source: source).spots.isEmpty, "a clean sky has none")
    let left = [MaskPoint(0, 0), MaskPoint(0.5, 0), MaskPoint(0.5, 1), MaskPoint(0, 1)]
    expect(Repairs.search(frame, scratches: false, kept: [], room: 200, sensitivity: 50, source: source, inside: left).spots.count == 2, "what the crop leaves out is left alone")
    let hand = [RepairSpot(centre: MaskPoint(0.2, 150.0 / Double(h)), radius: 0.01)]
    expect(Repairs.search(frame, scratches: false, kept: hand, room: 200, sensitivity: 50, source: source).spots.count == specks.count - 1, "one repaired by hand is not found again")
    let few = Repairs.search(frame, scratches: false, kept: [], room: 2, sensitivity: 50, source: source)
    expect(few.spots.count == 2 && few.more, "no more than there is room for, and says so")
    let healed = frame.healed(all.spots)
    let worst = healed.pixels.withUnsafeBufferPointer { px in specks.map { abs(px[($0.1 * w + $0.0) * 3] / (0.3 + 0.2 * Float($0.1) / Float(h)) - 1) }.max()! }
    expect(worst < 0.03, "and the sky is even again (worst \(worst))")

    // A scratch across the sky: found along its line, healed, and only when scratches are asked for.
    // Thin as a hair, and as wide as only a smaller size shows it.
    for half in [1.0, 1.5, 3, 5] {
    let from = (x: 150.0, y: 420.0), to = (x: 760.0, y: 300.0)
    let clean = sky([])
    var px = clean.pixels.withUnsafeBufferPointer(Array.init)
    let line = RepairShape(points: [CGPoint(x: from.x, y: from.y), CGPoint(x: to.x, y: to.y)], radius: half)
    for y in 0..<h { for x in 0..<w where line.distance(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) < half { for c in 0..<3 { px[(y * w + x) * 3 + c] *= 1.8 } } }
    let scratched = DecodedFrame(pixels: FloatRGBPixels(px), width: w, height: h)
    let lines = Repairs.search(scratched, scratches: true, kept: [], room: 200, sensitivity: 50, source: source)
    expect(lines.spots.count == 1 && lines.spots[0].along != nil && lines.spots[0].found == true, "one scratch \(2 * half) px wide, one stroke (\(lines.spots.count))")
    guard lines.spots.count == 1 else { continue }
    let ends = lines.spots[0].points.map { CGPoint(x: $0.x * Double(w), y: $0.y * Double(h)) }
    expect(ends.allSatisfy { line.distance($0) < half + 1 } && hypot(ends.first!.x - ends.last!.x, ends.first!.y - ends.last!.y) > 580, "along all of it (\(ends.first!) … \(ends.last!), off by \(ends.map { line.distance($0) }.max()!))")
    expect(Repairs.search(scratched, scratches: false, kept: [], room: 200, sensitivity: 50, source: source).spots.isEmpty, "a scratch is not dust")
    expect(Repairs.search(sky(specks), scratches: true, kept: [], room: 200, sensitivity: 50, source: source).spots.isEmpty, "nor dust a scratch")
    expect(Repairs.search(scratched, scratches: true, kept: lines.spots, room: 200, sensitivity: 50, source: source).spots.isEmpty, "one already healed is not found again")
    let mended = scratched.healed(lines.spots)
    let off = mended.pixels.withUnsafeBufferPointer { m in clean.pixels.withUnsafeBufferPointer { c in
        (0..<w * h).map { abs(m[$0 * 3] / c[$0 * 3] - 1) }.max()! } }
    expect(off < 0.08, "and it is gone (worst \(off))")
    }
}
try dustTests()
try repairTests()

func edgeWordsTest() {
    func words(_ film: String, _ name: String, gate: String, own: String? = nil) -> ParamValue? {
        var r = PhotoRecipe.standard
        r.filmStock = film; r.filmBorderEnabled = true; r.overscanFormat = gate; r.edgeText = own
        return r.engineDelta(filmName: name, imageAspect: 1.5, stamp: PhotoStamp())["overscan_edge_text"]
    }
    expect(words("kodak_gold_200", "Kodak Gold 200", gate: "135") == .string("KODAK GB 200-7"), "Gold 200's own words on 135")
    expect(words("kodak_gold_200", "Kodak Gold 200", gate: "120_6x7") == .string("KODAK 200"), "and on 120")
    expect(words("kodak_portra_400", "Kodak Portra 400", gate: "135") == .string("KODAK PORTRA 400"), "a film that prints its name")
    expect(words("kodak_portra_400", "Kodak Portra 400", gate: "135", own: "my roll") == .string("MY ROLL"), "the owner's words")
    expect(words("kodak_kodachrome_64", "Kodak Kodachrome 64", gate: "135", own: "my roll") == .string(""), "no words where no print is known")
}
edgeWordsTest()

func colourSwapTest() {
    var b = ColorBalance()
    expect(!b.canSwapTints, "nothing to swap in neutral wheels")
    b.shadows = ColorZone(hue: 200, saturation: 0.4, luminance: -0.1); b.highlights = ColorZone(hue: 30, saturation: 0.2, luminance: 0.3)
    expect(b.canSwapTints, "two tints to swap")
    b.swapTints()
    expect(b.shadows == ColorZone(hue: 30, saturation: 0.2, luminance: -0.1) && b.highlights == ColorZone(hue: 200, saturation: 0.4, luminance: 0.3),
           "the tints change places, the luminances stay")
}
colourSwapTest()

// Where a repair lies on the screen: the crop's own resampling read backwards, whatever the crop.
func repairPlaceTests() {
    let w = 300, h = 200
    let frame = DecodedFrame(pixels: FloatRGBPixels((0..<(w * h * 3)).map { i in
        let x = Float(i / 3 % w) + 0.5, y = Float(i / 3 / w) + 0.5
        return i % 3 == 0 ? x / Float(w) : i % 3 == 1 ? y / Float(h) : 0
    }), width: w, height: h)
    let source = PixelSize(width: w, height: h), size = CGSize(width: w, height: h)
    var crops = [FrameCrop(), FrameCrop(cx: 0.4, cy: 0.55, width: 0.5, height: 0.6)]
    for turns in 0..<4 { for mirrored in [false, true] {
        crops.append(FrameCrop(cx: 0.45, cy: 0.5, width: 0.5, height: 0.5, angle: 7, turns: turns, mirrored: mirrored, keystoneV: 0.4, keystoneH: -0.25))
    } }
    for (k, crop) in crops.enumerated() {
        let cut = frame.applying(crop)
        let fit = PictureFit(picture: CGSize(width: cut.width, height: cut.height), view: CGSize(width: 400, height: 500), zoom: 2.5, pan: CGSize(width: 40, height: -30))
        let place = RepairPlace(source: source, crop: crop, fit: fit)
        var worst = 0.0, back = 0.0
        for j in 1..<8 { for i in 1..<8 {
            let ix = i * cut.width / 8, iy = j * cut.height / 8, n = CGPoint(x: (Double(ix) + 0.5) / Double(cut.width), y: (Double(iy) + 0.5) / Double(cut.height))
            let at = cut.pixels.withUnsafeBufferPointer { (Double($0[(iy * cut.width + ix) * 3]), Double($0[(iy * cut.width + ix) * 3 + 1])) }
            let on = CGPoint(x: fit.rect.minX + n.x * fit.rect.width, y: fit.rect.minY + n.y * fit.rect.height), s = place.photo(on)
            worst = max(worst, abs(s.x - at.0) * Double(w), abs(s.y - at.1) * Double(h))
            let again = place.view(s)
            back = max(back, hypot(again.x - on.x, again.y - on.y))
            let q = crop.sourcePoint(shown: n, source: size)
            worst = max(worst, abs(s.x - q.x) * Double(w), abs(s.y - q.y) * Double(h))
        } }
        expect(worst < 0.6, "crop \(k): the photo under the finger (\(worst) px)")
        expect(back < 1e-6, "crop \(k): and back (\(back))")
        // A disc's centre and size, and the finger that takes it or its source.
        let c = place.photo(CGPoint(x: 200, y: 250))
        let spot = RepairSpot(centre: c, radius: 0.02 * place.long, shift: RepairShift(0.1 * place.long, 0))
        let there = place.shape(spot, by: spot.shift!).anchor
        expect(place.grip(CGPoint(x: 203, y: 250), of: spot, reach: 12) == .repair, "crop \(k): on the repair")
        expect(place.grip(there, of: spot, reach: 12) == .origin, "crop \(k): on its source")
        expect(place.grip(CGPoint(x: 400 - there.x, y: 500 - there.y), of: spot, reach: 12) == nil, "crop \(k): on neither")
    }

    // Where a new one is taken from: inside the picture shown, clear of the others, another each time it is asked again.
    var noise = SystemRandomNumberGenerator()
    let speckled = DecodedFrame(pixels: FloatRGBPixels((0..<(w * h * 3)).map { _ in Float.random(in: 0.3...0.32, using: &noise) }), width: w, height: h)
    let shown = [MaskPoint(0.4, 0.3), MaskPoint(0.8, 0.3), MaskPoint(0.8, 0.8), MaskPoint(0.4, 0.8)]
    let spot = RepairSpot(centre: MaskPoint(0.45, 0.4), radius: 0.015), other = RepairSpot(centre: MaskPoint(0.5, 0.4), radius: 0.02)
    let first = Repairs.sourced(spot, others: [other], tried: [], on: speckled, source: source, inside: shown)
    expect(first.shift.map { Repairs.fits(spot, $0, source, inside: shown) } == true, "taken from inside the picture shown")
    let second = Repairs.sourced(first, others: [other], tried: [first.shift!], on: speckled, source: source, inside: shown)
    expect(second.shift.map { hypot($0.dx - first.shift!.dx, $0.dy - first.shift!.dy) > 0.03 } == true, "another place when asked again")
    let huge = RepairSpot(centre: MaskPoint(0.5, 0.5), radius: 0.32, clone: true)
    expect(Repairs.sourced(huge, others: [], tried: [], on: speckled, source: source, inside: shown).shift == nil, "no room for a clone's source: none")
    let small = RepairSpot(centre: MaskPoint(0.45, 0.4), radius: 0.015, clone: true)
    let its = Repairs.sourced(small, others: [], tried: [], on: speckled, source: PixelSize(width: 3000, height: 2000), inside: shown).shift
    expect(its.map { near(($0.dx * 3000).rounded(), $0.dx * 3000, 1e-6) && near(($0.dy * 3000).rounded(), $0.dy * 3000, 1e-6) } == true, "a clone's at whole pixels of the photo")
}
repairPlaceTests()

// A picture Core Image cuts (无胶片, the original) lies where the film's frame is cut, at 16 bits; one made smaller keeps its edges.
func cropPictureTests() {
    let page = CGSize(width: 1600, height: 1200)
    var slid = FrameCrop(), cut = FrameCrop()
    slid.setRect(CGRect(x: 0.45, y: -0.3, width: 1600, height: 1200), in: page)
    cut.setRect(CGRect(x: 100, y: 0, width: 800, height: 600), in: page)
    expect(slid.snapped(in: page).isIdentity && cut.snapped(in: page) == cut, "a drag that went nowhere is no crop")
    let w = 300, h = 200, space = CGColorSpace(name: CGColorSpace.displayP3)!
    func levels(_ image: CGImage) -> [UInt16] {
        var out = [UInt16](repeating: 0, count: image.width * image.height * 4)
        let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        CGContext(data: &out, width: image.width, height: image.height, bitsPerComponent: 16, bytesPerRow: image.width * 8, space: space, bitmapInfo: info)!
            .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return out
    }
    func picture(_ w: Int, _ h: Int, _ value: (Int, Int, Int) -> Double) -> CGImage {
        var px = (0..<(w * h * 4)).map { UInt16((min(max(value($0 / 4 % w, $0 / 4 / w, $0 % 4), 0), 1) * 65535).rounded()) }
        let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        return CGContext(data: &px, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: space, bitmapInfo: info)!.makeImage()!
    }
    func value(_ x: Int, _ y: Int, _ c: Int) -> Double { c == 0 ? 0.2 + 0.6 * (Double(x) + 0.5) / 300 : c == 1 ? 0.2 + 0.6 * (Double(y) + 0.5) / 200 : 0.5 }
    let frame = DecodedFrame(pixels: FloatRGBPixels((0..<(w * h * 3)).map { Float(value($0 / 3 % w, $0 / 3 / w, $0 % 3)) }), width: w, height: h)
    let whole = picture(w, h, value)
    var crops: [FrameCrop] = []
    for turns in 0..<4 { for mirrored in [false, true] {
        crops.append(FrameCrop(cx: 0.41, cy: 0.55, width: 0.513, height: 0.61, turns: turns, mirrored: mirrored))
        crops.append(FrameCrop(cx: 0.45, cy: 0.5, width: 0.5, height: 0.5, angle: 7, turns: turns, mirrored: mirrored))
        crops.append(FrameCrop(cx: 0.45, cy: 0.5, width: 0.5, height: 0.5, angle: -4, turns: turns, mirrored: mirrored, keystoneV: 0.4, keystoneH: -0.25))
    } }
    crops.append(FrameCrop(angle: 5).fitted(in: CGSize(width: w, height: h)))         // up to the photograph's edge
    for (k, crop) in crops.enumerated() {
        let cut = frame.applying(crop)
        guard let made = crop.render(whole, space: space) else { expect(false, "cut \(k): made"); continue }
        expect((made.width, made.height) == (cut.width, cut.height), "cut \(k): \(made.width)x\(made.height), the frame's \(cut.width)x\(cut.height)")
        guard (made.width, made.height) == (cut.width, cut.height) else { continue }
        let px = levels(made)
        var worst = 0.0
        cut.pixels.withUnsafeBufferPointer { f in
            for i in 0..<(cut.width * cut.height) { for c in 0..<2 {
                worst = max(worst, abs(Double(f[i * 3 + c]) - Double(px[i * 4 + c]) / 65535) / 0.6 * Double(c == 0 ? w : h))
            } }
        }
        expect(worst < 0.3, "cut \(k): where the frame is cut (\(worst) px)")         // (0.25: Core Image's half floats)
        expect(Set((0..<(cut.width * cut.height)).map { px[$0 * 4] }).count > 110, "cut \(k): at 16 bits")      // 8 bits have 80 levels here
    }
    for (w, h, long) in [(302, 403, 192), (400, 225, 301), (500, 333, 192), (403, 302, 5000)] {
        let small = CIImage(cgImage: picture(w, h) { _, _, _ in 0.5 }).noLonger(than: long)
        let k = min(1, Double(long) / Double(max(w, h)))
        expect(small.extent == CGRect(x: 0, y: 0, width: (Double(w) * k).rounded(), height: (Double(h) * k).rounded()), "\(w)x\(h) at \(long): \(small.extent)")
        let px = levels(CIContext().createCGImage(small, from: small.extent, format: .RGBA16, colorSpace: space)!)
        let off = (0..<(px.count / 4)).map { abs(Double(px[$0 * 4]) / 65535 - 0.5) }.max()!
        expect(off < 0.002, "\(w)x\(h) at \(long): its edges as bright as its middle (\(off))")
    }
}
cropPictureTests()

// The export's size: full on a big phone with the film edge, smaller where the phone or the disk is, never over 1.
func exportMemoryTests() {
    let gb = 1_073_741_824.0, original = 8064.0 * 6048, print = 8064.0 * 5376 * 1.513     // 48.8 MP in a 135 gate
    func plan(_ available: Double, _ physical: Double, _ disk: Double, edge: Bool = true) -> ExportMemory {
        ExportMemory(original: original, print: edge ? print : original, filmEdge: edge, available: available * gb,
                     physical: physical * gb, disk: disk * gb)
    }
    let big = plan(5.5, 11.6, 100)
    expect(big.share == 1 && big.files && big.longEdge(of: 8064) == nil, "12 GB phone: the film edge at full size, in files")
    expect(plan(5.5, 11.6, 100, edge: false).share == 1, "12 GB phone: 48 MP without the edge is full size")
    let small = plan(3.0, 5.6, 100)
    expect(small.files && small.share > 0.3 && small.share < 0.7, "6 GB phone: smaller (\(small.share))")
    let full = plan(5.5, 11.6, 0.5)
    expect(!full.files && near(full.share, (5.5 * gb - 400 * 1_048_576) / (original * 165), 1e-9), "no room on the disk: planes in memory, the old size")
    expect(plan(0.3, 11.6, 100).longEdge(of: 8064) == 1024, "no memory left: the smallest size, not zero")
    let twelve = ExportMemory(original: 12.2e6, print: 12.2e6, filmEdge: false, available: 1.5 * gb, physical: 3 * gb, disk: 20 * gb)
    expect(twelve.share == 1, "12 MP is full size on a 3 GB phone")
    let plain = ExportMemory(original: original, print: original, filmEdge: false, available: 3 * gb, physical: 5.6 * gb, disk: 0, noFilm: true)
    expect(plain.share == 1 && !plain.files, "a 48 MP picture without a film is full size on a 6 GB phone")
    func part(_ mp: Double) -> ExportMemory {
        ExportMemory(original: mp * 1e6, print: mp * 1e6, filmEdge: false, available: 1.5 * gb, physical: 3 * gb, disk: 20 * gb, keepInMemory: true)
    }
    expect(!part(9).files && part(9).share == 1, "a zoomed part stays in memory while it fits")
    expect(part(12.2).files && part(12.2).share == 1, "a part too large for memory goes in files")
}
exportMemoryTests()

// The zoom: the picture under the fingers, the edges held, and the part of the full-size photo that is on screen.
func zoomTests() {
    let view = CGSize(width: 440, height: 520), photo = CGSize(width: 4000, height: 3000)
    func near(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 1e-6 && abs(a.y - b.y) < 1e-6 }
    let whole = PictureFit(picture: photo, view: view)
    expect(whole.rect == CGRect(x: 0, y: 95, width: 440, height: 330), "fitted in the middle")
    expect(whole.visible == CGRect(x: 0, y: 0, width: 1, height: 1), "all of it in view")
    expect(PictureFit(picture: photo, view: view, zoom: 1, pan: CGSize(width: 50, height: -50)).rect == whole.rect, "nothing to move at 1x")
    let far = PictureFit(picture: photo, view: view, zoom: 3, pan: CGSize(width: 9999, height: -9999))
    expect(far.rect.minX == 0 && far.rect.maxY == 520, "a zoomed picture stops at the view's edges")
    expect(PictureFit(picture: photo, view: view, zoom: 1.4, pan: CGSize(width: 0, height: 99)).rect.midY == 260, "no way up or down while it is shorter than the view")

    // What lies between the fingers stays there: pinched, then both moved, then one lifted and the other still moving.
    let place = CGPoint(x: 150, y: 300), under = whole.point(place)
    func shown(_ f: PictureFingers, most: CGFloat = 16) -> PictureFit {
        let to = f.moved(most: most)
        return PictureFit(picture: photo, view: view, zoom: to.zoom, pan: to.pan)
    }
    var f = PictureFingers()
    f.beginPinch(at: CGSize(width: place.x - 220, height: place.y - 260))
    f.pinch(4)
    expect(near(shown(f).point(place), under), "a pinch keeps what is under it")
    f.drag(CGSize(width: 30, height: -20))
    expect(near(shown(f).point(CGPoint(x: 180, y: 280)), under), "and takes it along")
    f.end(pinch: true, zoom: shown(f).zoom, pan: shown(f).held)
    expect(near(shown(f).point(CGPoint(x: 180, y: 280)), under), "nothing jumps as the pinch ends")
    f.drag(CGSize(width: 40, height: 0))
    expect(near(shown(f).point(CGPoint(x: 190, y: 300)), under), "the drag goes on")
    f.end(pinch: false, zoom: shown(f).zoom, pan: shown(f).held)
    expect(near(shown(f).point(CGPoint(x: 190, y: 300)), under), "nothing jumps as the drag ends")
    var late = PictureFingers(zoom: 2, pan: CGSize(width: 10, height: 0))       // a drag first, the pinch in the middle of it
    late.drag(CGSize(width: 25, height: 5))
    let held = shown(late).point(place)
    late.beginPinch(at: CGSize(width: place.x - 220, height: place.y - 260))
    expect(near(shown(late).point(place), held), "nothing jumps as a pinch joins a drag")
    late.pinch(1.5)
    expect(near(shown(late).point(place), held), "the pinch is about the fingers, not where the drag began")
    late.end(pinch: false, zoom: shown(late).zoom, pan: shown(late).held)
    expect(near(shown(late).point(place), held), "nothing jumps as the drag ends first")
    late.pinch(99)
    expect(shown(late).zoom == 16 && shown(late, most: 5).zoom == 5, "no further than allowed")
    late.pinch(0.01)
    expect(shown(late).zoom == 1 && shown(late).rect == whole.rect, "and back to the whole picture, no smaller")

    // The part on screen, at a whole fraction of the photo.
    let full = (width: 8064, height: 6048)
    let quarter = ZoomPart(CGRect(x: 0.5, y: 0.25, width: 0.25, height: 0.25), pixels: 4032, full: full)
    expect(quarter.step == 2 && quarter.width == 4032 && quarter.height == 3024, "half the size for half the pixels")
    expect(quarter.keep == PixelBox(x: 1915, y: 680, width: 1210, height: 908), "the part and a tenth more round it \(quarter.keep)")
    expect(quarter.serves(CGRect(x: 0.51, y: 0.26, width: 0.25, height: 0.25), step: 2), "a small pan needs no other part")
    expect(!quarter.serves(CGRect(x: 0.6, y: 0.25, width: 0.25, height: 0.25), step: 2), "a larger one does")
    expect(!quarter.serves(CGRect(x: 0.55, y: 0.3, width: 0.1, height: 0.1), step: 1), "so does a closer look")
    expect(quarter.serves(CGRect(x: 0.55, y: 0.3, width: 0.1, height: 0.1), step: 3), "stepping back does not")
    let corner = ZoomPart(CGRect(x: 0.9, y: 0.9, width: 0.1, height: 0.1), pixels: 99_999, full: full)
    expect(corner.step == 1 && corner.keep.x + corner.keep.width == 8064 && corner.keep.y + corner.keep.height == 6048, "never past the photo's edge")
    let all = ZoomPart(CGRect(x: 0.9, y: 0.9, width: 0.1, height: 0.1), pixels: 99_999, full: full, least: 2, whole: true)
    expect(all.keep == PixelBox(x: 0, y: 0, width: 4032, height: 3024) && all.rect == CGRect(x: 0, y: 0, width: 1, height: 1), "the whole frame where the look needs it")
    let odd = ZoomPart(CGRect(x: 0, y: 0, width: 1, height: 1), pixels: 1000, full: (width: 4001, height: 3001))
    expect(odd.step == 4 && odd.width == 1000 && odd.height == 750 && odd.rect.maxX < 1 && odd.rect.maxX > 0.999, "a size that does not divide: the last pixels are left to the preview")
}
zoomTests()

// MARK: - the wall's zoom

func wallTests() {
    let width: CGFloat = 440, stops = [1, 3, 5, 15], seen: CGFloat = 956
    func wall(_ n: Int, of count: Int = 400, top: CGFloat = 250, whole: [CGFloat]? = nil) -> WallLattice {
        var w = WallLattice()
        (w.stops, w.width, w.top, w.count, w.whole) = (stops, width, top, count, whole)
        w.rest(n)
        return w
    }
    func close(_ a: CGFloat, _ b: CGFloat, _ by: CGFloat = 1e-6) -> Bool { abs(a - b) <= by }
    /// What shows in a cell of the lattice, all sheets together: 1 where the wall is not seen through.
    func covered(_ w: WallLattice, _ r: Int, _ c: Int) -> CGFloat {
        var through: CGFloat = 1
        for (k, s) in w.sheets.enumerated() {
            if let i = s.spot(r, c, of: w.count) { through *= 1 - w.strength(i, k) { _, _ in true } }
        }
        return 1 - through
    }

    /// Whether each photo of a row that lies in the same cell in several sheets is drawn once, and strongly.
    func once(_ w: WallLattice, _ r: Int) -> Bool {
        (-20..<20).allSatisfy { c in
            let all = w.sheets.enumerated().compactMap { k, s in s.spot(r, c, of: w.count).map { ($0.photo, w.strength($0, k) { _, _ in true }) } }
            return Set(all.map(\.0)).count != 1 || all.map(\.1).filter { $0 > 0 } == [1]
        }
    }

    // At rest: the first photo at the top left, the last of a row at the right edge, a finger finds the photo it is on.
    for n in stops {
        let w = wall(n)
        expect(close(w.frame(0, w.sheet).minX, 0) && close(w.frame(0, w.sheet).minY, 250), "\(n) a row begin at the top left")
        expect(close(w.frame(n - 1, w.sheet).maxX, width), "\(n) a row end at the right edge")
        expect([0, 7, 123, 399].allSatisfy { i in let f = w.frame(i, w.sheet); return w.photo(at: CGPoint(x: f.midX, y: f.midY)) == i }, "\(n) a row, a finger finds its photo")
        expect(close(w.frame(399, w.sheet).maxY, 250 + w.height), "\(n) a row, as high as its rows")
        let rows = w.photos(w.sheet, from: 1000, to: 1000 + seen)
        expect(rows.lowerBound % n == 0 && w.frame(rows.lowerBound, w.sheet).maxY > 1000 && (rows.lowerBound < n || w.frame(rows.lowerBound - n, w.sheet).maxY <= 1000), "\(n) a row, no row above what is seen")
    }
    expect(wall(3).photo(at: CGPoint(x: 9, y: 100)) == nil && wall(3).photo(at: CGPoint(x: 9, y: 100), nearest: true) == 0, "nothing above the wall, but a photo nearest to it")
    expect(wall(3, of: 4).photo(at: CGPoint(x: 400, y: 450)) == nil && wall(3, of: 4).photo(at: CGPoint(x: 400, y: 450), nearest: true) == 3, "nothing behind the last photo")

    // Five a row to three: nothing until the fingers have gone a fifth of the way, then three a row under the same fingers.
    var w = wall(5)
    let p = CGPoint(x: 300, y: 1300), held = w.photo(at: p)!, before = w.frame(held, w.sheet)
    w.begin(at: p)
    w.pinch(by: 1.1, from: p, to: p)
    expect(w.sheets.count == 1 && w.columns == 5, "a small pinch only scales")
    let f = w.frame(held, w.sheet)
    expect(close((p.x - f.minX) / f.width, (p.x - before.minX) / before.width, 0.01) && close((p.y - f.minY) / f.height, (p.y - before.minY) / before.height, 0.01), "about the fingers")
    w.pinch(by: 1.05, from: p, to: p)
    expect(w.sheets.map(\.columns) == [3, 5] && w.columns == 3, "then three a row come up under the five")
    let three = w.sheets[0], five = w.sheets[1]
    expect(three.col + three.span.lowerBound >= five.col && three.col + three.span.upperBound <= five.col + 5, "its columns among the five")
    var least: CGFloat = 1
    for _ in 0..<60 {
        _ = w.step(1 / 60, free: false, keep: false)
        for r in five.row + 2..<five.row + 30 { for c in 0..<5 { least = min(least, covered(w, r, c)) } }
    }
    expect(least > 0.999, "no cell is seen through while they change \(least)")
    expect(w.sheets[1].shown == 0 && w.strength(w.sheets[0].spot(0), 0) { _, _ in true } == 1, "held still, the change goes on to its end")

    var fine = wall(15)
    fine.begin(at: p)
    fine.pinch(by: 1.4, from: p, to: p)
    expect(fine.columns == 15 && fine.sheets.count == 1, "from fifteen it takes more")
    fine.pinch(by: 1.05, from: p, to: p)
    expect(fine.columns == 5, "to five")

    // Let go: no jump, then the three fill the width, and the row under the fingers is still there.
    let at = w.frame(held, w.sheet).midY, scrolled: CGFloat = 900
    let y = w.letGo(at: p, speed: 0)
    let offset = y - (p.y - scrolled)
    w.move(by: offset - scrolled)
    expect(close(w.frame(held, w.sheet).midY - offset, at - scrolled, 1e-6), "nothing jumps as the fingers let go")
    var steps = 0
    while w.step(1 / 60, free: true, keep: false), steps < 200 { steps += 1 }
    expect(steps < 60 && w.sheets == [WallLattice.Sheet(columns: 3)] && close(w.pitch, w.pitch(3)) && w.origin == CGPoint(x: 0, y: 250), "at rest within a second \(steps)")
    let after = w.frame(held, w.sheet)
    expect(after.minY - offset <= p.y - scrolled && after.maxY - offset + 2 >= p.y - scrolled, "the held photo's row is under the fingers")

    // Three to five: the sides are filled at once, the change comes a little later; turning back takes more than a tremble.
    w = wall(3)
    w.begin(at: p)
    w.pinch(by: 0.98, from: p, to: p)
    expect(w.columns == 3 && w.sheets.map(\.columns) == [3, 5], "narrower than the screen, five a row fill the sides")
    let row = w.sheets[0].row + w.photo(at: p)! / 3
    let filled = w.sheets[1].col + w.sheets[1].span.lowerBound..<w.sheets[1].col + w.sheets[1].span.upperBound
    expect(filled.allSatisfy { covered(w, row, $0) == 1 }, "at once")
    expect(filled.lowerBound <= 0 && filled.upperBound >= 3, "five columns round the three")
    w.pinch(by: 0.97, from: p, to: p)
    expect(w.columns == 5, "and come up")
    w.pinch(by: 1.05, from: p, to: p)
    expect(w.columns == 5, "fingers that tremble change nothing")
    w.pinch(by: 1.09, from: p, to: p)
    expect(w.columns == 3 && w.sheets.count == 2, "fingers that go back bring the three back")

    // One long pinch goes through every stop, out and back; past the ends it is held back.
    w = wall(1)
    w.begin(at: p)
    var seenStops = [1]
    for _ in 0..<90 { w.pinch(by: 0.96, from: p, to: p); if seenStops.last != w.columns { seenStops.append(w.columns) } }
    expect(seenStops == [1, 3, 5, 15] && w.pitch > w.pitch(15) * 0.8, "out through every stop \(seenStops)")
    for _ in 0..<200 { w.pinch(by: 1.04, from: p, to: p); if seenStops.last != w.columns { seenStops.append(w.columns) } }
    expect(seenStops == [1, 3, 5, 15, 5, 3, 1] && w.pitch < w.pitch(1) * 1.25, "and in again \(seenStops)")

    // The photos in the row under the fingers only grow or shrink: each stays in its cell from one arrangement to the next. Let
    // go, the wall glides on to its rest, and there is a photo in every cell that comes in at a side.
    for (from, by) in [(1, 0.97), (3, 0.97), (5, 0.97), (15, 1.03), (5, 1.03), (3, 1.03)] as [(Int, CGFloat)] {
        for photo in stride(from: 3000, to: 3015, by: from > 5 ? 4 : 1) {
            for x in [40, 220, 400] as [CGFloat] {
                w = wall(from, of: 6000)
                let q = CGPoint(x: x, y: w.frame(photo, w.sheet).midY), held = w.spot(at: q)!, name = "\(from) a row, photo \(held.photo) at \(x)"
                w.begin(at: q)
                while w.columns == from { w.pinch(by: by, from: q, to: q) }
                let rows = w.sheets.map { s in (-20..<20).map { s.spot(held.row, $0, of: w.count)?.photo } }
                expect(zip(rows[0], rows[1]).allSatisfy { $0 == nil || $1 == nil || $0 == $1 }, "\(name): its row is the same in both")
                expect(w.spot(at: q)?.photo == held.photo, "\(name): it is where it was")
                expect(once(w, held.row), "\(name): it does not dissolve into itself")
                let on = w.spot(at: q)!, page = w.letGo(at: q, speed: 0) - q.y
                w.move(by: page)
                let begun = w.frame(held.photo, w.sheet, turn: on.turn)
                var least: CGFloat = 1, single = true
                while w.step(1 / 60, free: true, keep: false) {
                    single = single && once(w, held.photo / w.columns - on.turn) && w.sheets.filter { w.signs($0) > 0 }.count < 2
                    let left = Int((-w.origin.x / w.pitch + 0.02).rounded(.down)), right = Int(((width - w.origin.x) / w.pitch - 0.02).rounded(.down))
                    for r in Int((q.y + page - seen / 2 - w.origin.y) / w.pitch)...Int((q.y + page + seen / 2 - w.origin.y) / w.pitch) {
                        for c in left...right { least = min(least, covered(w, r, c)) }
                    }
                }
                expect(least > 0.999, "\(name): no hole on the way to rest \(least)")
                expect(single, "\(name): one picture and one set of signs on the way to rest")
                expect(abs(w.frame(held.photo, w.sheet, turn: on.turn).midX - begun.midX) < width * 0.67, "\(name): not far \(begun.midX) \(w.frame(held.photo, w.sheet, turn: on.turn).midX)")
            }
        }
    }

    // Let go, it goes on to the next stop the way the fingers last went: the same pinches as made in Photos, by the size of a tile.
    func lands(_ from: Int, _ sizes: CGFloat...) -> Int {
        var w = wall(from)
        w.begin(at: p)
        for size in sizes { let k = pow(size / w.pitch, 1 / 8); for _ in 0..<8 { w.pinch(by: k, from: p, to: p) } }
        _ = w.letGo(at: p, speed: 0)
        return w.columns
    }
    for (from, to, went) in [(15, 5, lands(15, 36.2)), (15, 5, lands(15, 65)), (15, 3, lands(15, 126)), (5, 15, lands(5, 80.8)), (5, 15, lands(5, 36.6)), (5, 1, lands(5, 265)),
                             (3, 15, lands(3, 53.3)), (3, 1, lands(3, 134.4, 160)), (1, 3, lands(1, 354)), (15, 15, lands(15, 36.5, 31.7))] {
        expect(went == to, "from \(from) a row to \(to): \(went)")
    }
    expect(lands(3, 143) == 3 && lands(3, 151) == 3, "a touch that hardly moved changes nothing")
    // Not as Photos, which goes on by a whole stop from there too.
    expect(lands(3, 86) == 5 && lands(15, 91) == 5 && lands(3, 134.4, 151.8) == 3, "at the size of a stop, that one")

    // Five a row to fifteen, let go at rest: as large, and as far dissolved, as Photos' frames 0.1, 0.17 and 0.23 s later.
    w = wall(5)
    w.begin(at: p)
    w.pinch(by: 0.95, from: p, to: p)
    w.pinch(by: 1 / 0.95, from: p, to: p)
    _ = w.letGo(at: p, speed: 0)
    expect(w.columns == 5, "back at five")
    w = wall(5)
    w.begin(at: p)
    w.pinch(by: 0.959, from: p, to: p)
    _ = w.letGo(at: p, speed: 0)
    for (frame, size, shown) in [(6, 60.4, 0.72), (10, 45.3, 0.92), (14, 37.5, 0.98)] as [(Int, CGFloat, CGFloat)] {
        while steps < 1000 + frame { if steps < 1000 { steps = 1000 }; _ = w.step(1 / 60, free: true, keep: false); steps += 1 }
        expect(close(w.pitch, size, 4) && close(w.sheets.last!.shown, shown, 0.07), "frame \(frame): \(w.pitch) \(w.sheets.last!.shown)")
    }

    // A second pinch before the wall is at rest: whatever it brings up has the photo now under the fingers in their row.
    w = wall(3)
    w.begin(at: p)
    for _ in 0..<12 { w.pinch(by: 0.87, from: p, to: p); _ = w.step(1 / 60, free: false, keep: false) }
    _ = w.letGo(at: p, speed: 0)
    for _ in 0..<12 { _ = w.step(1 / 60, free: true, keep: false) }
    let other = CGPoint(x: 300, y: 900), now = w.photo(at: other)!
    expect(w.sheets.count > 1 && w.columns == 15, "still on its way")
    w.begin(at: other)
    var seenAt: Set<Int> = []
    for _ in 0..<40 {
        w.pinch(by: 1.08, from: other, to: other)
        _ = w.step(1 / 60, free: false, keep: false)
        seenAt.insert(w.columns)
        expect(w.photo(at: other) == now, "\(w.columns) a row about the second pinch's photo")
    }
    expect(seenAt == [15, 5, 3, 1], "through every stop")

    // At the top of the page the rows the new arrangement has no photos for go, and the wall's edge moves to its first row.
    w = wall(3)
    let low = CGPoint(x: 200, y: 700)
    w.begin(at: low)
    w.pinch(by: 0.9, from: low, to: low)
    let top = w.edge
    while w.sheets[1].shown < 1 { _ = w.step(1 / 60, free: false, keep: false) }
    expect(covered(w, 0, 1) == 0 && w.edge > top + w.pitch * 0.9, "a row less above")

    // One a row, photos show whole: their own heights at rest, squares where they come up.
    let tall: [CGFloat] = (0..<400).map { $0 % 3 == 0 ? 0.75 : $0 % 3 == 1 ? 4.0 / 3 : 0.5 }
    let whole = WallLattice.whole(400) { tall[$0] }
    w = wall(1, whole: whole)
    expect(close(w.frame(0, w.sheet).minY, 250) && close(w.frame(1, w.sheet).height, (width + 2) * 4 / 3 - 2, 0.01), "one a row in their own shapes")
    expect((1..<400).allSatisfy { close(w.frame($0, w.sheet).minY, w.frame($0 - 1, w.sheet).maxY + 2, 1e-4) }, "one under the other")
    expect(close(w.frame(399, w.sheet).maxY, 250 + w.height, 1e-4), "as high as all of them")
    let mid = w.frame(200, w.sheet), q = CGPoint(x: mid.midX, y: mid.midY)
    expect(w.photo(at: q) == 200 && w.photos(w.sheet, from: mid.minY + 1, to: mid.maxY - 1) == 200..<201, "a finger finds the photo")
    w.begin(at: q)
    expect(close(w.frame(200, w.sheet).minY, mid.minY, 1e-6) && close(w.frame(150, w.sheet).minY, wall(1, whole: whole).frame(150, w.sheet).minY, 1e-6), "nothing moves as the pinch begins")
    w.pinch(by: 0.9, from: q, to: q)
    expect(w.columns == 3 && w.sheets[1].row + 200 / 3 == w.sheets[0].row + 200, "three a row round the held photo")
    // Held still on the way, the change goes on, slowly; back at its own size the old arrangement is there again.
    w = wall(3)
    w.begin(at: p)
    for _ in 0..<3 { w.pinch(by: 0.97, from: p, to: p); _ = w.step(1 / 60, free: false, keep: false) }
    for _ in 0..<12 { _ = w.step(1 / 60, free: false, keep: false) }
    expect(w.sheets.last!.shown > 0.4 && w.sheets.last!.shown < 0.7, "half way after a fifth of a second \(w.sheets.last!.shown)")
    for _ in 0..<4 { w.pinch(by: 1.0235, from: p, to: p); _ = w.step(1 / 60, free: false, keep: false) }
    for _ in 0..<6 { _ = w.step(1 / 60, free: false, keep: false) }
    expect(w.columns == 3 && w.sheets.last!.shown == 0, "and back \(w.sheets.last!.shown)")

    w = wall(3, whole: whole)
    let on = w.frame(200, w.sheet)
    w.begin(at: CGPoint(x: on.midX, y: on.midY))
    w.pinch(by: 1.45, from: CGPoint(x: on.midX, y: on.midY), to: CGPoint(x: on.midX, y: on.midY))
    let square = w.frame(200, w.sheets[0])
    expect(w.columns == 1 && close(square.width, square.height, 3) && close(square.midY, on.midY, 1), "it comes up as a square, where the held photo is")
    let to = w.letGo(at: CGPoint(x: on.midX, y: on.midY), speed: 0)
    w.move(by: to - on.midY)
    while w.step(1 / 60, free: true, keep: false) {}
    expect(close(w.frame(200, w.sheet).midY, to, 1.5), "and grows about its middle")

    // The photos of one section, from any of them.
    let films = [0, 0, 0, 1, 2, 2, 2, 2, 5]
    expect(films.indices.allSatisfy { i in WallLattice.run(around: i, of: films.count) { films[$0] == films[i] } == films.firstIndex(of: films[i])!..<films.lastIndex(of: films[i])! + 1 }, "a section from any of its photos")
    expect(WallLattice.run(around: 0, of: 1) { _ in true } == 0..<1, "a section of one")
}
wallTests()

// MARK: 一卷: the film camera's mechanism, a roll from box to box

func rollTests() {
    var s = RollState()
    s.length = 12
    expect(s.step == .openBack && s.release() == .blocked, "empty: open it; unwound it does not fire")
    s.openBack()
    expect(s.step == .insert && !s.take() && !s.hook(), "nothing to take or hook")
    expect(s.insert() && !s.insert() && s.step == .hook, "in once")
    expect(s.hook() && s.step == .windOpen, "the leader on the spool")
    expect(s.wind(to: 0.5) == .moving && s.wind(to: 0.3) == .moving && s.stroke == 0.5, "a stroke in two goes")
    expect(s.wind(to: 1) == .done && s.wound && s.count == 0 && s.step == .close, "the counter waits while the back is open")
    s.close()
    expect(s.step == .blank(fire: true) && s.release() == .blank, "a blank")
    expect(s.wind(to: 1) == .done && s.wind(to: 1) == .locked && s.release() == .blank, "not wound twice; the second blank")
    expect(s.number(next: 1) == nil, "no number before the first picture")
    expect(s.wind(to: 1) == .done && s.frame == 1 && s.step == .shoot, "the first picture")
    expect(s.number(next: 1) == 1 && s.number(next: 36) == 36, "cocked: the number the next picture gets")
    for k in 1...12 {
        expect(s.release() == .picture(k) && s.release() == .blocked, "picture \(k)")
        expect(s.number(next: k + 1) == k && s.number(next: 1) == 36, "after picture \(k): the last one's number, 36 before 1")
        if k < 12 { expect(s.wind(to: 1) == .done, "wind \(k)") }
    }
    expect(s.atEnd && s.step == .wind && s.wind(to: 1) == .stuck && !s.wound && s.step == .end, "the lever stops: the roll is at its end")
    expect(s.crank(by: 1) == .blocked && s.turned == 0, "the crank is held")
    s.pressRewind()
    expect(s.step == .crank && s.crank(by: -3) == .turning && s.turned == 0, "backwards does nothing")
    var turns = 0.0
    while s.crank(by: 0.25) == .turning, turns < 99 { turns += 0.25 }
    expect(s.rewound && !s.hooked && turns > 3 && turns < 6 && s.step == .openToTake, "back in the cassette after \(turns) turns")
    s.openBack()
    expect(!s.fogged && s.step == .take && s.take() && s.step == .insert, "out, unharmed")

    // Closed with the leader loose: it winds and fires, and nothing is on it.
    s = RollState()
    s.openBack(); _ = s.insert(); s.close()
    expect(s.wind(to: 1) == .done && s.step == .notCaught && s.pulled == 0 && s.release() == .blank && s.frame == nil, "wound without film")
    // Opened half way through.
    s = RollState(); s.length = 36
    s.openBack(); _ = s.insert(); _ = s.hook(); _ = s.wind(to: 1); s.close()
    for _ in 0..<5 { _ = s.release(); _ = s.wind(to: 1) }
    s.openBack()
    expect(s.fogged && s.count == 0 && s.step == .fogging, "light on the film")
    s.close(); _ = s.release()
    var left = 0
    while s.wind(to: 1) != .stuck, left < 99 { left += 1; _ = s.release() }
    expect(left == s.length + 2 - 6 && s.step == .end, "the film left is the film left, whatever the counter says")
    let kept = try! JSONDecoder().decode(RollState.self, from: JSONEncoder().encode(s))
    expect(kept == s, "kept between launches")
    // Pressed by mistake: the next wind takes the button out again.
    s = RollState(); s.cassette = true; s.hooked = true; s.count = 4; s.pressRewind()
    expect(s.step == .crank && s.wind(to: 1) == .done && !s.releasing && s.step == .shoot, "the button springs out")
}
rollTests()

func rollMeterTests() {
    func near(_ a: Double, _ b: Double, _ by: Double) -> Bool { abs(a - b) <= by }
    for (name, speed) in [("Kodak Portra 400", 400.0), ("Ilford HP5 Plus 400", 400), ("Ilford FP4 Plus 125", 125), ("Kodak Vision2 500T", 500), ("Kodak Ektachrome E100 (E-4000)", 100), ("Kodak T-Max P3200", 3200),
                          ("Kodak Double-X 5222", 250), ("Fujifilm Superia Reala", 100), ("Fujifilm F-64D", 64), ("Kodak Vision 500T (5263)", 500), ("Fujifilm Neopan 100 Acros II", 100)] {
        expect(RollMeter.speed(ofFilm: name) == speed, "\(name) is \(speed)")
    }
    // Full sun: sunny 16 on a 400 film (1/400 at f/16) is what the phone's meter asks for.
    var m = RollMeter()
    m.light = 1.78 * 1.78 / (16 * 16)
    expect(near(m.error(seconds: 1 / 400, stop: 16, speed: 400), 0, 1e-9), "sunny 16")
    expect(near(m.error(seconds: 1 / 100, stop: 16, speed: 400), 2, 1e-9) && near(m.error(seconds: 1 / 400, stop: 16, speed: 100), -2, 1e-9), "two stops over, two under")
    expect(near(m.error(seconds: 1 / 400, stop: 8, speed: 400), 2, 1e-9), "f/8 lets four times the light in")
    let sun = m.exposure(seconds: 1 / 125)
    expect(sun.iso == 50 && sun.seconds < 1 / 125 && near(sun.seconds * sun.iso, m.light / 2, 1e-9), "too bright for 1/125 at f/1.78: shorter")
    m.light = 1.0 / 60 * 800
    let room = m.exposure(seconds: 1 / 30)
    expect(near(room.seconds, 1 / 30, 1e-12) && near(room.iso, 200, 1e-9), "a room: as long as asked")
    let dark = m.exposure(seconds: 1 / 1000)
    expect(dark.seconds == 1 / 1000 && dark.iso == 6400, "too dark: the time holds, the ISO is at its end")
    m.light = 200
    expect(m.exposure(seconds: .infinity) == (1, 100), "no longer than the phone can")
    expect(RollMeter().error(seconds: 1, stop: 2, speed: 400) == 0, "no light read yet")
    // The ring and the lens.
    expect(RollMeter.nearness(ring: 0) == 0 && near(RollMeter.nearness(ring: 1), 1 / 0.7, 1e-9) && near(RollMeter.nearness(ring: 3.0 / 9), 1.0 / 3, 1e-9), "the ring's marks")
    var last = -1.0
    for k in 0...90 { let n = RollMeter.nearness(ring: Double(k) / 90); expect(n > last && n.isFinite, "the ring goes one way"); last = n }
    m.lens = RollMeter.far * (1 - 0.5 * m.nearest)                    // something 2 m away
    expect(near(m.subject, 0.5, 1e-9), "2 m")
    for stop in [2.0, 5.6, 16] { expect(near(m.lens(ring: 0.5, stop: stop), m.lens, 1e-9), "on the mark the lens stays where the autofocus has it") }
    expect(m.sharp(ring: 0.3, stop: 5.6) && !m.sharp(ring: 0.3, stop: 4) && m.sharp(ring: 0, stop: 16) && !m.sharp(ring: 0, stop: 11), "2 m: sharp from f/5.6 at 3.3 m, from f/16 at infinity")
    let off = [2.0, 5.6, 16].map { abs(m.lens(ring: 0.3, stop: $0) - m.lens) }
    expect(off[0] > off[1] && off[1] > off[2] && off[2] > 0, "off the mark: more blur wide open")
    expect((0...1).contains(m.lens(ring: 1.43, stop: 2)) && m.lens(ring: 0, stop: 2) == RollMeter.far, "never past its ends")
    let f = RollMeter.frame(phone: 24), g = RollMeter.frame(phone: 26)
    expect(near(f.width * 4 / (f.height * 3), 1.5, 1e-9) && near(f.width, 0.89, 0.01) && g.width < 1 && RollMeter.frame(phone: 30).width == 1, "a 3:2 frame inside the phone's picture")
}
rollMeterTests()

/// 冲胶卷: every process goes through to the strip; the bell, the late and the lazy hand; what a print's look is.
func filmRollTests() {
    for (p, baths) in [(FilmProcess.silver, 4), (.c41, 3), (.e6, 4)] {
        var t = FilmTank()
        t.close(); t.pour(); t.open()
        expect(t.step == .load, "\(p): nothing before the film is on the reel")
        for _ in 0..<20 { t.wind(by: 0.06) }
        expect(t.step == .lid && t.wound == 1, "\(p): wound")
        t.close()
        for k in 0..<baths {
            expect(t.step == .pour && t.bath == k, "\(p): bath \(k) is next")
            t.pour()
            expect(!t.empty(p), "\(p): not poured out at once")
            var seconds = 0.0
            while !t.ready(p) { t.tick(1.0 / 60, p); seconds += 1.0 / 60; if t.turns < t.due(p) { t.turn() }; if seconds > 60 { break } }
            expect(abs(seconds - p.baths[k].seconds) < 0.1 && t.turns == p.baths[k].turns, "\(p): bath \(k) takes \(seconds) s, \(t.turns) turns")
            for _ in 0..<180 { t.tick(1.0 / 60, p) }                       // three seconds to get to the sink
            expect(t.empty(p), "\(p): poured out")
        }
        expect(t.push == 0 && t.step == .open, "\(p): by the book")
        t.open(); t.hang()
        expect(t.step == .done, "\(p): on the light box")
        let back = try? JSONDecoder().decode(FilmTank.self, from: JSONEncoder().encode(t))
        expect(back == t, "\(p): kept")
    }
    func first(late: Double, turns: Int, _ p: FilmProcess) -> Double {
        var t = FilmTank(); t.wind(by: 1); t.close(); t.pour()
        for _ in 0..<turns { t.turn() }
        for _ in 0..<Int((p.baths[0].seconds + late) * 60) { t.tick(1.0 / 60, p) }
        _ = t.empty(p); return t.push
    }
    expect(first(late: 0.1, turns: 0, .silver) == -0.5 && first(late: 0.1, turns: 3, .c41) == -0.25, "never turned over: half a stop short")
    expect(abs(first(late: 600, turns: 6, .c41) - 2) < 1e-6 && abs(first(late: 600, turns: 6, .silver) - 2) < 1e-6, "forgotten: two stops at the most")
    let some = first(late: 12, turns: 6, .c41)
    expect(some > 0.7 && some < 2, "late: \(some)")
    let sum = [FilmProcess.silver, .c41, .e6].map { $0.baths.reduce(0) { $0 + $1.seconds } }
    expect(sum.allSatisfy { $0 > 25 && $0 < 45 }, "about a minute with the hands' work: \(sum)")
    // The look.
    let shot = RollShot(file: "a.dng", isRAW: true, film: "kodak_portra_400", frame: 7, ev: -1.2, width: 0.9, height: 0.8, fog: 3)
    var roll = FilmRoll(film: "kodak_portra_400", length: 3, shots: [shot]); roll.push = 0
    var base = PhotoRecipe.standard; base.params[FilmParam.grainAmount.key] = 1.5
    let plain = roll.look(of: shot, on: base, slide: false)
    expect(plain.params[FilmParam.exposureCompensation.key] == -1.2 && plain.adjustments == base.adjustments && plain.leakKind == "wash" && plain.leakAmount == 3, "as exposed, with its fog")
    expect(roll.look(of: shot, on: base, slide: false, mark: 4).params[FilmParam.printBrightness.key] == -1 && FilmRoll.seconds(at: 4) == 16 && FilmRoll.seconds(at: 0) == 8, "twice the time: a stop darker")
    expect(roll.look(of: shot, on: base, slide: true, mark: 4).params[FilmParam.printBrightness.key] == base.params[FilmParam.printBrightness.key], "a slide has no enlarger")
    roll.push = 2
    expect(roll.look(of: shot, on: base, slide: false).params[FilmParam.grainAmount.key] == 1.8 && roll.look(of: shot, on: base, slide: false).adjustments?.contrast == 18, "over-developed: coarser and harder")
    var used = roll; used.shots[0].printed = UUID()
    expect(roll.left.count == 1 && used.left.isEmpty, "printed")
    let kept = try? JSONDecoder().decode([FilmRoll].self, from: JSONEncoder().encode([used]))
    expect(kept == [used], "a roll is kept")
    let old = try? JSONDecoder().decode(RollShot.self, from: Data(#"{"file":"a","isRAW":true,"film":"f","frame":1,"ev":0,"width":0.9,"height":0.8}"#.utf8))
    expect(old != nil && old?.printed == nil, "shots of the first version")
}
filmRollTests()

func videoTests() {
    // Apple Log: the white paper's own figures.
    for (code, light) in [(Float(0.488272), Float(0.18)), (1, 12.0), (0.150477, 0)] { expect(abs(AppleLog.linear(code) - light) < 0.002 * max(1, light), "log \(code): \(AppleLog.linear(code))") }
    for light in stride(from: Float(-0.05), to: 12, by: 0.037) { expect(abs(AppleLog.linear(AppleLog.code(light)) - light) < 0.0005 * max(1, light), "there and back \(light)") }
    for wide in [false, true] {
        let m = AppleLog.toProPhoto(wide: wide), white = m * SIMD3<Float>(1, 1, 1)
        expect(abs(white.x - 1) < 0.002 && abs(white.y - 1) < 0.002 && abs(white.z - 1) < 0.002, "white stays white: \(white)")
        // Down to Y: every primary's share of the light is what its colour space says.
        let y = SIMD3<Float>(0.28804, 0.71188, 0.00009), shares = SIMD3((m.columns.0 * y).sum(), (m.columns.1 * y).sum(), (m.columns.2 * y).sum())
        if !wide { expect(abs(shares.x - 0.279) < 0.01 && abs(shares.y - 0.675) < 0.01, "Rec. 2020's luminances (D50): \(shares)") }
    }
    expect(AppleLog.videoLevel.count == 1024 && zip(AppleLog.videoLevel, AppleLog.videoLevel.dropFirst()).allSatisfy(<=), "levels rise")
    let grey = Int(AppleLog.videoLevel[Int(64 + 876 * 0.488272)])
    expect(abs(ViewfinderCalibration.sceneLog2ByLuma[grey] - log2(0.18)) < 0.1, "grey as grey: \(grey)")

    // The exposure noted while recording.
    var c = FilmClip(file: "a.mov", look: .standard, negative: "log", codec: "hevc", space: "709", size: "4k", fps: 30)
    expect(c.ev(at: 1) == 0, "nothing noted")
    c.note(0.5, at: 0); c.note(0.5, at: 1); c.note(0.505, at: 2)
    expect(c.exposures.count == 1 && c.ev(at: 9) == 0.5, "held")
    c.note(1.5, at: 10)
    expect(c.ev(at: 5) == 0.5 && c.ev(at: 9.9) == 0.5 && c.ev(at: 10) == 1.5 && abs(c.ev(at: 9.975) - 1) < 1e-6 && c.ev(at: 20) == 1.5, "held, then moved: \(c.exposures)")
    var slide = c; slide.exposures = []
    for i in 0...30 { slide.note(Double(i) / 30, at: Double(i) / 30) }
    expect((0...30).allSatisfy { abs(slide.ev(at: Double($0) / 30) - Double($0) / 30) < 1e-9 }, "followed")
    expect(FilmClip.pieces(frames: 1) == 1 && FilmClip.pieces(frames: 60) == 1 && FilmClip.pieces(frames: 61) == 2, "pieces")
    let back = try? JSONDecoder().decode(FilmClip.self, from: JSONEncoder().encode(c))
    expect(back == c, "kept")
    c.look.params[FilmParam.exposureCompensation.key] = 1; c.look.exposureMethod = "protect_highlights"; c.look.filmBorderEnabled = true; c.look.autoPlacement = true
    let d = c.delta(at: 20, filmName: "f", aspect: 16.0 / 9)
    func same(_ k: String, _ v: ParamValue) -> Bool { "\(d[k].map { "\($0)" } ?? "")" == "\(v)" }
    expect(same("exposure_compensation_ev", .number(2.5)) && same("auto_exposure", .bool(false)) && same("overscan_active", .bool(false)) && same("date_imprint_active", .bool(false)), "the frame's own exposure, no meter, no edge")

    // The choices, and what a lens lacks.
    typealias V = VideoSettings
    let all = V.Offer(rates4K: [24, 25, 30, 60], rates1080: [30, 60], spaces: V.Space.allCases, proRes: true)
    var v = V(); v.film = true
    expect(v.take == .later && v.captured == .log && v.file.codec == .hevc && v.file.space == .log && v.printSpace == .rec709, "on film: a log original")
    expect(v.fitted(to: all) == v, "nothing to change")
    v.codec = .hq; v.space = .hlg; v.negativeCodec = .lt; v.negativeSpace = .log2
    expect(v.fitted(to: all) == v && v.file.codec == .lt && v.printSpace == .rec709, "ProRes in, ProRes out")
    let plain = V.Offer(rates4K: [30], rates1080: [30], spaces: [.rec709, .p3], proRes: false), poor = v.fitted(to: plain)
    expect(poor.take == .live && poor.codec == .hevc && poor.space == .rec709 && poor.captured == .rec709, "no log: at once")
    v.film = false
    expect(v.take == .plain && v.captured == .hlg && v.file.space == .hlg, "the camera's own")
    v.codec = .h264
    expect(v.fitted(to: all).codec == .hevc && v.file.codec == .hevc, "no HLG in H.264")
    v.space = .p3; v.fps = 25; v.size = .hd
    expect(v.fitted(to: all).codec == .h264 && v.fitted(to: all).fps == 30, "a rate it lacks")
    expect(v.fitted(to: V.Offer()) == { var x = v; x.space = .rec709; x.later = false; x.negativeCodec = .hevc; return x }(), "before the lens is known")
    let store = UserDefaults(suiteName: "spektra-core-logic")!
    store.removePersistentDomain(forName: "spektra-core-logic")
    expect(V.saved(store) == V(), "defaults")
    store.set("1080", forKey: V.sizeKey); store.set("h264", forKey: V.codecKey); store.set(60, forKey: V.fpsKey)        // as 2.2.5 left them
    expect(V.saved(store).size == .hd && V.saved(store).codec == .h264 && V.saved(store).fps == 60 && V.saved(store).later, "older choices kept")
    v.film = false; v.save(store)
    expect(V.saved(store) == v, "kept")
    store.removePersistentDomain(forName: "spektra-core-logic")
}
videoTests()
// MARK: Sony's files (stars given in the camera, the distortion its RAWs carry)
func sonyTests() {
    func stars(_ text: String) -> Int { CameraStars.read(Data(("II*\u{0}…" + text).utf8)) }
    expect(stars("<xmp:Rating>4</xmp:Rating>") == 4, "stars as a camera writes them")
    expect(stars("xmp:Rating=\"3\" xmp:Label") == 3, "stars as Lightroom writes them")
    expect(stars("<xmp:Rating>-1</xmp:Rating>") == 0, "rejected is no star")
    expect(stars("xmp:RatingPercent=\"75\" xmp:Rating='2'") == 2, "another tag that begins the same")
    expect(stars("") == 0 && stars("xmp:Rating") == 0 && stars("xmp:Rating=") == 0 && CameraStars.read(Data()) == 0, "nothing, or cut off")
    expect(CameraStars.read(Data("xx<xmp:Rating>5<".utf8).dropFirst(2)) == 5, "a slice of a file")

    /// A little-endian TIFF: maker, one sub-directory with the list.
    func file(maker: String, _ list: [Int16]) -> Data {
        var d = Data([0x49, 0x49, 0x2A, 0, 8, 0, 0, 0])
        func u16(_ v: Int) { d.append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255)]) }
        func u32(_ v: Int) { u16(v & 0xFFFF); u16(v >> 16) }
        u16(2); u16(0x010F); u16(2); u32(5); u32(38); u16(0x014A); u16(4); u32(1); u32(44); u32(0)          // 8 … 38
        d.append(contentsOf: Array(maker.utf8.prefix(5))); d.append(0)                                       // 38 … 44
        u16(1); u16(0x7037); u16(8); u32(list.count); u32(62); u32(0)                                        // 44 … 62
        for v in list { u16(Int(UInt16(bitPattern: v))) }
        return d
    }
    let pincushion: [Int16] = [16, 5, 2, 2, 5, 11, 20, 32, 49, 68, 95, 128, 167, 216, 273, 340, 417]       // FE 16-35 GM at 32 mm
    let barrel: [Int16] = [16] + (1...16).map { Int16(-8 * $0 * $0) }
    guard let steps = SonyLens.distortion(in: file(maker: "SONY\0", pincushion)) else { return expect(false, "Sony's list is read") }
    expect(steps.count == 16 && abs(steps[15] - (1 + 417.0 / 16384)) < 1e-12, "Sony's list is read")
    expect(SonyLens.distortion(in: file(maker: "NIKON", pincushion)) == nil, "no other maker's")
    expect(SonyLens.distortion(in: file(maker: "SONY\0", [16] + [Int16](repeating: 0, count: 16))) == nil, "a lens that needs nothing")
    let whole = file(maker: "SONY\0", pincushion)
    for n in 0..<whole.count { expect(SonyLens.distortion(in: whole.prefix(n)) == nil, "cut off at \(n)") }
    // No point of the frame's edge asks for one outside the file, and somewhere it comes right up to it.
    for list in [pincushion, barrel] {
        let steps = SonyLens.distortion(in: file(maker: "SONY\0", list))!, corner = hypot(3.0, 2), scale = SonyLens.enlargement(steps, side: 2 / corner)
        let reach = stride(from: 2 / corner, through: 1, by: 0.001).map { SonyLens.at($0 / scale, steps) / scale }.max()!
        expect(reach < 1.0002 && reach > 0.999, "the edges are filled, no more than needed (\(reach))")
    }
}
sonyTests()

// 拍摄地点: what a place becomes in the file.
func placeTests() {
    let noon = Date(timeIntervalSince1970: 1_798_804_805)       // 2027-01-01 12:00:05 UTC
    func gps(_ lat: Double, _ lon: Double, _ alt: Double, _ vertical: Double = 5) -> [String: Any] {
        CLLocation(coordinate: .init(latitude: lat, longitude: lon), altitude: alt, horizontalAccuracy: 8, verticalAccuracy: vertical, timestamp: noon).gps
    }
    let coventry = gps(52.38, -1.56, 90), sydney = gps(-33.86, 151.21, -3)
    expect(coventry["Latitude"] as? Double == 52.38 && coventry["LatitudeRef"] as? String == "N", "north")
    expect(coventry["Longitude"] as? Double == 1.56 && coventry["LongitudeRef"] as? String == "W", "west has no sign")
    expect(sydney["Latitude"] as? Double == 33.86 && sydney["LatitudeRef"] as? String == "S" && sydney["LongitudeRef"] as? String == "E", "south and east")
    expect(sydney["Altitude"] as? Double == 3 && sydney["AltitudeRef"] as? Int == 1, "under the sea")
    expect(gps(1, 1, 50, -1)["Altitude"] == nil, "no height where none is known")
    expect(coventry["DateStamp"] as? String == "2027:01:01" && coventry["TimeStamp"] as? String == "12:00:05", "the time in UTC")
}
placeTests()

// The films' few words: every film the pickers list has its own, none that they hold back.
func characterTests() {
    let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../../engine/build/assets").standardizedFileURL
    let catalog = StockCatalog.load(resources: assets), all = catalog.films + catalog.slides
    guard !all.isEmpty else { return print("  (no engine/build/assets: the films' words not checked)") }
    let shown = all.filter { !StockCatalog.heldBack.contains($0.id) }
    expect(shown.allSatisfy { $0.character != nil }, "no words for \(shown.filter { $0.character == nil }.map(\.id))")
    expect(Set(shown.compactMap(\.character)).count == shown.count, "two films with the same words")
    expect(all.allSatisfy { !StockCatalog.heldBack.contains($0.id) || $0.character == nil }, "words for a film held back")
    expect(shown.allSatisfy { ($0.character ?? "").count <= 11 }, "too long for the strip")
    expect(catalog.papers.count == 9 && Set(catalog.papers.compactMap(\.character)).count == 9, "every paper its own words")
    expect(catalog.papers.allSatisfy { ($0.character ?? "").count <= 8 }, "too long for a tile beside 推荐")
}
characterTests()
// 发给别人 / 上网 leaves the place out; only the person's own word keeps it out under another preset.
func presetTests() {
    let all = Dictionary(uniqueKeysWithValues: ExportPreset.all.map { ($0.id, $0) })
    guard let daily = all["daily"], let share = all["share"] else { return expect(false, "the presets are there") }
    var o = ExportOptions()
    expect(daily.matches(o), "a new install is on 日常")
    share.apply(to: &o)
    expect(o.keepLocation == false && o.keepMetadata && share.matches(o), "shared without the place")
    share.apply(to: &o)
    daily.apply(to: &o)
    expect(o.keepLocation == nil && daily.matches(o), "the place is back for one's own")
    o.keepLocation = false
    share.apply(to: &o)
    daily.apply(to: &o)
    expect(o.keepLocation == false, "switched off by hand it stays off")
    o = ExportOptions(format: .jpeg, colorSpace: .sRGB)
    expect(!share.matches(o), "the old settings still have the place: not ticked")
    let old = try? JSONDecoder().decode(ExportOptions.self, from: Data(#"{"format":"jpeg","colorSpace":"sRGB","quality":0.9,"destination":"photos","keepMetadata":true}"#.utf8))
    expect(old != nil && old?.placeHiddenByPreset == nil, "settings kept before read as they were")
}
presetTests()
print(failures == 0 ? "core logic: \(checks) checks passed" : "core logic: \(failures) of \(checks) checks FAILED")
exit(failures == 0 ? 0 : 1)
