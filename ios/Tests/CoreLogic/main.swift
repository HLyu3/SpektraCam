//  Core logic tests (run with `ios/Tests/CoreLogic/run.sh`): the recipe's JSON stays readable across versions,
//  the curve interpolation holds at its edges, the HDR maths stays finite. Plain asserts, a line per failure.

import CoreGraphics
import Foundation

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
    let unknownKind = "{\"id\":\"\(UUID().uuidString)\",\"kind\":\"brush\"}"
    expect((try? decode(LocalAdjustment.self, unknownKind)) == nil, "an unknown local layer kind is refused")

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
    let stamp = Date(timeIntervalSince1970: 1_800_000_000)
    let a = old.engineDelta(filmName: "Portra 400", imageAspect: 1.5, stamp: stamp, shootingData: "")
    let b = old.engineDelta(filmName: "Portra 400", imageAspect: 1.5, stamp: stamp, shootingData: "")
    expect(a == b, "engineDelta is deterministic")
    for key in ["auto_exposure", "scene_curve", "leak_kind", "leak_edge", "camera_filter", "overscan_active",
                "film_format_mm", "print_exposure", "date_imprint_active", "lens_aberrations_active"] {
        expect(a[key] != nil, "engineDelta sends \(key)")
    }
    expect(a["overscan_active"] == .bool(true), "the film edge reaches the wire")
    expect(a["leak_kind"] == .string("off"), "no leak is sent as off")
    let pe = a["print_exposure"]?.doubleValue ?? .nan
    expect(pe.isFinite && pe > 0, "print_exposure is a positive number")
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

// MARK: - run

for (name, run) in [("recipe", recipeTests), ("params", paramValueTests), ("curves", curveTests), ("hdr", hdrTests)] as [(String, () throws -> Void)] {
    do { try run() } catch { failures += 1; print("FAIL \(name): threw \(error)") }
}
wireTests()
viewfinderTests()
print(failures == 0 ? "core logic: \(checks) checks passed" : "core logic: \(failures) of \(checks) checks FAILED")
exit(failures == 0 ? 0 : 1)
