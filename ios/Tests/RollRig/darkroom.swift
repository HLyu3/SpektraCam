//  darkroom.swift — draws 一卷's darkroom on the Mac, without the app: see darkroom.sh.

import AppKit
import RealityKit
import Metal
import simd

@MainActor func deg(_ d: Float) -> Float { d * .pi / 180 }

@MainActor func run() async throws {
    let args = CommandLine.arguments, out = args[1], shots = args.dropFirst(2), t0 = Date()
    let room = try Darkroom()
    let lab = Engraving(77, 39.6, dots: 16, ground: rgb(0.93, 0.62, 0.10))
    lab.text("SPEKTRA", -10, 8, 5, grey(0.05)); lab.text("400", -10, -3, 9, grey(0.05))
    try room.buildTank([.init(name: "彩显", colour: rgb(0.62, 0.36, 0.22), body: 0.55), .init(name: "漂定", colour: rgb(0.30, 0.07, 0.035), body: 0.95), .init(name: "水", colour: rgb(0.70, 0.80, 0.86), body: 0.18)],
                       film: rgb(0.33, 0.28, 0.26), shell: lab.image())
    try room.buildTrays(["显影", "停显", "定影"], silver: true)
    let shelf = try RollShelf(); shelf.root.isEnabled = false
    for (k, film) in [nil, rgb(0.87, 0.525, 0.42), nil, rgb(0.62, 0.63, 0.65), nil].enumerated() {
        let (r, t) = try shelf.roll(.init(label: lab.image(), film: film.map { c in let e = Engraving(76, 35, dots: 10, ground: c), w = Engraving(76, 35, dots: 10, ground: grey(1)); e.c.setFillColor(rgb(0.25, 0.1, 0.07)); for x in [-37, 1] { e.c.fill(CGRect(x: x, y: -12, width: 36, height: 24)) }; w.c.setFillColor(grey(0)); for k in 0..<16 { for y in [CGFloat(-14.35), 14.35] { w.c.fill(CGRect(x: -36.6 + CGFloat(k) * 4.75, y: y - 1.4, width: 1.98, height: 2.8)) } }; return (e.image(), w.image(), 2) }, name: ["Kodak Portra 400", "Kodak Gold 200", "Fujifilm Superia X-TRA 400", "Kodak Tri-X 400", "Kodak Ektar 100"][k], line: film == nil ? "36 张 · 未冲" : "已印 1 / 3 张", day: "12/29"), turned: [6, -14, -9, 20, 12][k])
        let x = (Float(k) - 2) * RollShelf.step
        r.position = SIMD3(x, 0, RollShelf.stands) + (k == 2 ? SIMD3(0, 9, 24) : .zero); t.position = SIMD3(x, -7.6, RollShelf.front + 0.3); shelf.root.addChild(r); shelf.root.addChild(t)
    }
    print("built in", Date().timeIntervalSince(t0))
    let white = try await RollMaterials.studio(), red = try await RollMaterials.safelight(rgb(1, 0.09, 0.03)), amber = try await RollMaterials.safelight(rgb(1, 0.42, 0.10))
    print("lights in", Date().timeIntervalSince(t0))
    let r = try RealityRenderer()
    r.entities.append(room.root); r.entities.append(shelf.root)
    let sun = DirectionalLight(); sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 16, depthBias: 2)
    sun.look(at: .zero, from: SIMD3(-1.2, 3, 1.6), relativeTo: nil); r.entities.append(sun)
    r.cameraSettings.colorBackground = .color(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); r.cameraSettings.isToneMappingEnabled = true
    let eye = PerspectiveCamera(); r.entities.append(eye); r.activeCamera = eye
    func light(_ k: Int) {
        r.lighting.resource = k == 2 ? red : k == 3 ? amber : white; r.lighting.intensityExponent = k == 0 ? -5.5 : k == 3 ? -1 : 0
        sun.light.color = k == 2 ? .init(red: 1, green: 0.10, blue: 0.04, alpha: 1) : k == 3 ? .init(red: 1, green: 0.5, blue: 0.16, alpha: 1) : .init(red: 1, green: 0.96, blue: 0.9, alpha: 1)
        sun.light.intensity = k == 0 ? 14 : k == 1 ? 1400 : 500
    }
    light(1)
    var photo: CGImage?
    if let p = ProcessInfo.processInfo.environment["PHOTO"], let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil) { photo = CGImageSourceCreateImageAtIndex(s, 0, nil) }
    let W = 1912, H = 880, dev = MTLCreateSystemDefaultDevice()!, queue = dev.makeCommandQueue()!
    for s in shots {
        let parts = s.split(separator: ":"), v = parts[1].split(separator: ",").map { Float($0)! }
        for kv in (parts.count > 2 ? parts[2].split(separator: ",") : []) {
            let p = kv.split(separator: "="), x = Float(p[1])!
            switch p[0] {
            case "set": room.wet.isEnabled = x == 0; room.dry.isEnabled = x == 1; shelf.root.isEnabled = x == 2
            case "light": light(Int(x))
            case "env": r.lighting.intensityExponent = x
            case "sun": sun.light.intensity = x
            case "blue": sun.light.color = .init(red: 1 - 0.45 * CGFloat(x), green: 1 - 0.25 * CGFloat(x), blue: 1, alpha: 1)
            case "wound": try room.wind(x, tail: x < 1)
            case "lid": room.lid.position = x == 1 ? .zero : Darkroom.lidHome
            case "cap": room.cap.isEnabled = x == 1
            case "reel": room.reel.isEnabled = x == 1; room.cassette.isEnabled = x == 1; room.tail.isEnabled = x == 1
            case "pour":
                let b = room.beakers[0], q = x * 1.35
                b.root.orientation = simd_quatf(angle: -q, axis: SIMD3(0, 0, 1)); b.root.position = Darkroom.tankHome + SIMD3(-104, 118, 0)
                try room.fill(b, level: 0.62, tilt: q)
                let spout = b.root.convert(position: SIMD3(36, 107, 0), to: room.root)
                try room.pour(spout, to: Darkroom.tankHome + SIMD3(0, 92, 0), b.tint)
            case "tilt": room.tank.orientation = simd_quatf(angle: deg(x), axis: SIMD3(0, 0, 1)); room.tank.position = Darkroom.tankHome + SIMD3(x == 0 ? 0 : 60, 40 + abs(x) * 0.3, 0)
            case "tray": room.paper.isEnabled = true; room.paper.position = Darkroom.tray(Int(x)) + SIMD3(0, Darkroom.inTray, 0)
            case "beam": if let photo { room.project(try RollMaterials.texture(photo).resource, light: x) }
            case "face": if let photo { room.face(try RollMaterials.texture(photo).resource) }
            case "hang": if let photo { try room.hang(photo, frames: 6); room.strip.isEnabled = true; room.strip.position = Darkroom.tankHome + SIMD3(0, x, 0) }
            default: break
            }
        }
        room.drift(0.4); room.layShadows()
        let target = SIMD3(v[3], v[4], v[5]) * 0.01, p = deg(v[0]), y = deg(v[1]), d = v[2] * 0.01
        eye.camera.fieldOfViewInDegrees = v[6]
        eye.look(at: target, from: target + SIMD3(sin(y) * cos(p), sin(p), cos(y) * cos(p)) * d, relativeTo: nil)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: W, height: H, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]; td.storageMode = .private
        let tex = dev.makeTexture(descriptor: td)!, output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: tex))
        for _ in 0..<3 { await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in try! r.updateAndRender(deltaTime: 0.02, cameraOutput: output, onComplete: { _ in c.resume() }) } }
        let buf = dev.makeBuffer(length: W * H * 4, options: .storageModeShared)!, cb = queue.makeCommandBuffer()!, bl = cb.makeBlitCommandEncoder()!
        bl.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: W, height: H, depth: 1), to: buf, destinationOffset: 0, destinationBytesPerRow: W * 4, destinationBytesPerImage: W * H * 4)
        bl.endEncoding(); cb.commit(); await cb.completed()
        let ctx = CGContext(data: buf.contents(), width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        try NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(parts[0]).png"))
    }
    print("all in", Date().timeIntervalSince(t0))
}
do { try await run() } catch { print("ERROR", error) }
exit(0)
