//  main.swift — draws 一卷's camera on the Mac, without the app: see run.sh.

import AppKit
import RealityKit
import Metal
import simd

@MainActor func deg(_ d: Float) -> Float { d * .pi / 180 }

@MainActor func run() async throws {
    let args = CommandLine.arguments
    let out = args[1], shots = args.dropFirst(2)
    let t0 = Date()
    let cam = try RollCamera()
    let env = try await RollMaterials.studio()
    print("built in", Date().timeIntervalSince(t0))
    let lab = Engraving(77, 39.6, dots: 16, ground: rgb(0.93, 0.62, 0.10))
    lab.c.setFillColor(grey(0.04)); lab.c.fill(CGRect(x: -38.5, y: -19.8, width: 77, height: 9))
    lab.text("SPEKTRA", -10, 8, 5, grey(0.05)); lab.text("400", -10, -3, 9, grey(0.05)); lab.text("36 EXP · 135", -10, -15.5, 2.6, grey(0.95))
    let box = Engraving(38, 27, dots: 24, ground: rgb(0.93, 0.62, 0.10))
    box.c.setFillColor(grey(0.04)); box.c.fill(CGRect(x: -19, y: -13.5, width: 38, height: 7.5))
    box.text("SPEKTRA", 0, 7, 4, grey(0.05)); box.text("400", 0, -1.2, 7, grey(0.05)); box.text("135 · 36 EXP", 0, -9.8, 2.2, grey(0.95))
    try cam.dress(label: lab.image(), box: box.image())
    let r = try RealityRenderer()
    cam.root.addChild(try cam.table())
    r.entities.append(cam.root)
    let sun = DirectionalLight(); sun.light.intensity = 1400; sun.light.color = .init(red: 1, green: 0.96, blue: 0.9, alpha: 1)
    sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 8, depthBias: 2)
    sun.look(at: .zero, from: SIMD3(-1.2, 3, 1.6), relativeTo: nil); r.entities.append(sun)
    let fill = DirectionalLight(); fill.light.intensity = 0; fill.light.color = .init(red: 1, green: 0.95, blue: 0.88, alpha: 1)
    fill.look(at: .zero, from: SIMD3(-0.8, 1.5, 3), relativeTo: nil); r.entities.append(fill)
    r.lighting.resource = env; r.lighting.intensityExponent = 0
    r.cameraSettings.colorBackground = .color(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
    r.cameraSettings.isToneMappingEnabled = true
    let eye = PerspectiveCamera(); r.entities.append(eye); r.activeCamera = eye
    let W = 1912, H = 880, dev = MTLCreateSystemDefaultDevice()!, queue = dev.makeCommandQueue()!
    for s in shots {
        // name:pitch,yaw,distance,tx,ty,tz,fov[:k=v,…]
        let parts = s.split(separator: ":"), v = parts[1].split(separator: ",").map { Float($0)! }
        cam.door.orientation = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
        for kv in (parts.count > 2 ? parts[2].split(separator: ",") : []) {
            let p = kv.split(separator: "="), x = Float(p[1])!
            switch p[0] {
            case "door": cam.door.orientation = simd_quatf(angle: deg(x), axis: SIMD3(0, 1, 0))
            case "lever": cam.lever.orientation = simd_quatf(angle: deg(x), axis: SIMD3(0, 1, 0))
            case "reach": cam.filmCoats = try RollCamera.filmMaterials(rgb(0.33, 0.28, 0.26)); try cam.lay(.threaded(), reach: x)
            case "loose": cam.filmCoats = try RollCamera.filmMaterials(rgb(0.33, 0.28, 0.26)); let q = FilmPath.loose(to: SIMD2(x, 17)); try cam.lay(q, reach: q.length)
            case "tilt": cam.body.orientation = simd_quatf(angle: deg(x), axis: SIMD3(1, 0, 0)); cam.body.position.y = 40
            case "dial": cam.shutterDial.orientation = simd_quatf(angle: deg(x), axis: SIMD3(0, 1, 0))
            case "ap": cam.apertureRing.orientation = simd_quatf(angle: deg(x), axis: SIMD3(0, 1, 0))
            case "fo": cam.focusRing.orientation = simd_quatf(angle: deg(x), axis: SIMD3(0, 1, 0))
            case "crank": cam.crank.orientation = simd_quatf(angle: deg(x), axis: SIMD3(0, 1, 0))
            case "knob": cam.rewind.position.y = 30 + x
            case "count": cam.counter.orientation = simd_quatf(angle: deg(x * 9), axis: SIMD3(0, 1, 0))
            case "out": cam.cassette.position = SIMD3(x, -15, 34)
            case "fill": fill.light.intensity = x
            case "fy": fill.look(at: .zero, from: SIMD3(-0.8, x, 3), relativeTo: nil)
            case "stop": try cam.stop(at: Int(x))
            default: break
            }
        }
        let target = SIMD3(v[3], v[4], v[5]) * 0.01, p = deg(v[0]), y = deg(v[1]), d = v[2] * 0.01
        eye.camera.fieldOfViewInDegrees = v[6]
        eye.look(at: target, from: target + SIMD3(sin(y) * cos(p), sin(p), cos(y) * cos(p)) * d, relativeTo: nil)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: W, height: H, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]; td.storageMode = .private
        let tex = dev.makeTexture(descriptor: td)!
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: tex))
        for _ in 0..<3 {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                try! r.updateAndRender(deltaTime: 0.02, cameraOutput: output, onComplete: { _ in c.resume() })
            }
        }
        let buf = dev.makeBuffer(length: W * H * 4, options: .storageModeShared)!, cb = queue.makeCommandBuffer()!, bl = cb.makeBlitCommandEncoder()!
        bl.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: W, height: H, depth: 1), to: buf, destinationOffset: 0, destinationBytesPerRow: W * 4, destinationBytesPerImage: W * H * 4)
        bl.endEncoding(); cb.commit(); await cb.completed()
        let ctx = CGContext(data: buf.contents(), width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(parts[0]).png"))
    }
    print("all in", Date().timeIntervalSince(t0))
}
do { try await run() } catch { print("ERROR", error) }
exit(0)
