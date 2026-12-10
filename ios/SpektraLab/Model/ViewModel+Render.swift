//  ViewModel+Render.swift — the render loop, Enable HDR, the Layer 2 (后期) pass and the histogram. Split out of ViewModel+Editor.swift (2026-12-03).

import Foundation
import SwiftUI
import Metal
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import ImageIO
import CoreImage
import Observation

extension ViewModel {
    // MARK: - the render loop


    /// Ask for a render. It runs when the current one is done and the user
    /// has stopped moving.
    func scheduleRender() {
        guard !exporting else { return }
        needsRender = true
        guard !engineLent else { return }       // the film grid has the session; its hand-back reopens and renders
        guard !renderInFlight else { return }
        // `@MainActor` on the closure: `Task { ... }` is `@Sendable` by
        // default, and a closure that captures a `MainActor`-isolated
        // `ViewModel` is not Sendable unless the closure says where it
        // runs. Without this, Swift 6's strict concurrency rejects it.
        renderTask = Task { @MainActor [weak self] in
            // A short settle, so a drag does not render on every frame. The
            // preview is a reprint of a cached negative — fast — but not free.
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard !Task.isCancelled else { return }
            await self?.renderNow()
        }
    }

    /// Render now, one at a time.
    func renderNow() async {
        guard renderInFlight == false else {
            NSLog("SpektraLab render: skipped, one in flight")
            needsRender = true          // run after it: a frame opened meanwhile must still be drawn
            return
        }
        guard let engine, let renderer else { return }
        guard frame != nil else { return }
        guard !engineLent else { needsRender = true; return }
        NSLog("SpektraLab render: start (dirty %d)", paramsDirty ? 1 : 0)

        // This render is consuming the request that is currently pending.
        // A change made while it is awaiting the engine sets the flag again.
        needsRender = false
        renderInFlight = true
        defer {
            renderInFlight = false
            // A request that arrived while this render was running runs now.
            if needsRender {
                scheduleRender()
            }
        }

        state = .rendering

        do {
            let dirty = paramsDirty
            let changed = currentEngineDelta()
            let place = currentRecipe.placesAutomatically
            let layer2 = recipe.finishActive ? Layer2Renderer.shared : nil
            let look = previewAdjustments
            let locals = recipe.finishLocals
            let plain: CGImage?
            if recipe.noFilm == true, let data = originalData {
                let edge = ImageDecoder.previewLongEdge, c = crop, hint = originalTypeHint
                plain = try await Task.detached(priority: .userInitiated) {
                    try Self.plainPicture(data, maxLongEdge: edge, crop: c, space: Layer2Renderer.previewSpace, typeHint: hint)
                }.value
            } else { plain = nil }
            let result = try await engine.perform { () -> PreviewFrame in
                if let plain, let layer2 = Layer2Renderer.shared {
                    let source = try layer2.source(plain)
                    return PreviewFrame(texture: try layer2.texture(source, look, locals: locals), source: source,
                                        width: plain.width, height: plain.height, elapsedMs: 0, progressID: "")
                }
                if dirty {
                    _ = try engine.setParams(changed)
                    // The exposure has to be recomputed when the
                    // compensation changed, or the print keeps the old EV; the placement with it (the delta just
                    // sent turned the scene latitude off again).
                    try engine.solve(placement: place)
                }

                // `live` is the interactive tier: the engine renders at the
                // live long edge (2048 px), which is what a phone screen can
                // show.
                if let layer2 {
                    let bitmap = try engine.renderBitmap(tier: "live", reprint: true)
                    let source = try layer2.source(bitmap.cgImage)
                    return PreviewFrame(texture: try layer2.texture(source, look, locals: locals), source: source,
                                        width: bitmap.width, height: bitmap.height,
                                        elapsedMs: bitmap.elapsedMs, progressID: "")
                }
                let r = try engine.render(tier: "live", reprint: true)
                return PreviewFrame(texture: r.texture, source: nil, width: r.width, height: r.height,
                                    elapsedMs: r.elapsedMs, progressID: r.progressID)
            }
            if dirty { paramsDirty = false }
            layer2Source = result.source
            show(result.texture)
            refreshHDR()
            renderIdentity = result.progressID.isEmpty
                ? UUID().uuidString
                : result.progressID
            lastRenderMs = result.elapsedMs
            NSLog("SpektraLab render: done %.0f ms", result.elapsedMs)
            state = .ready
            statusText = String(format: String(localized: "渲染完成 · %.0f ms · %d×%d"),
                                result.elapsedMs, result.width, result.height)
        } catch {
            // The state stays `.failed`. It used to be forced back to `.ready`
            // right here, which is the worst possible outcome: no error shown,
            // `renderedTexture` nil, and every slider disabled with no
            // explanation.
            NSLog("SpektraLab render: FAILED %@", error.localizedDescription)
            state = .failed(error.localizedDescription)
            statusText = String(localized: "渲染失败：\(error.localizedDescription)")
        }
    }

    /// The file written off the main actor.
    nonisolated static func write(_ image: CGImage, options: ExportOptions, source: Data?,

                                          gainMap: HDRGainMap.Attachment?, name: String?) async throws -> URL {
        try ExportWriter.write(image, options: options, sourceData: source, gainMap: gainMap, name: name)
    }

    // MARK: - Enable HDR


    /// The canvas follows the photo's switch: the session's curve asked again (it follows the paper, the
    /// exposure and the enlarger; cached by the engine), or HDR off.
    /// A slide (scanned, never printed) with HDR on and no 后期: its HDR is its two renditions' ratio. With 后期 on,
    /// the ratio of the engine's pictures would lift what the edit put down (upstream's review), so the curve.
    var isSlideHDR: Bool {
        recipe.hdr == true && catalog.stock(recipe.filmStock)?.type == .positive && !recipe.finishActive
    }

    /// The slide's two renditions on the preview session, and the canvas's gain from them.
    func refreshSlideGain() {
        guard isSlideHDR, let engine, let device = renderer?.device else { renderer?.setSlideGain(nil, top: 1); return }
        Task { @MainActor in
            do {
                let (sdr, hdr) = try await engine.perform { () -> (CGImage, CGImage) in
                    let s = try engine.renderBitmap(tier: "live", reprint: true).cgImage
                    _ = try engine.setParams(HDRSlide.renditionDelta)
                    defer { _ = try? engine.setParams(HDRSlide.restoreDelta) }
                    let h = try engine.renderBitmap(tier: "live", reprint: true).cgImage
                    return (s, h)
                }
                let plane = await Task.detached(priority: .userInitiated) { HDRSlide.gainPlane(sdr: sdr, hdr: hdr) }.value
                guard isSlideHDR, let plane else { renderer?.setSlideGain(nil, top: 1); return }
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: plane.width, height: plane.height, mipmapped: false)
                guard let tex = device.makeTexture(descriptor: d) else { return }
                plane.log2Gain.withUnsafeBytes {
                    tex.replace(region: MTLRegionMake2D(0, 0, plane.width, plane.height), mipmapLevel: 0,
                                withBytes: $0.baseAddress!, bytesPerRow: plane.width * 4)
                }
                renderer?.setSlideGain(tex, top: plane.top)
                NSLog("SpektraLab hdr: slide gain %dx%d, top %.2f", plane.width, plane.height, plane.top)
            } catch {
                NSLog("SpektraLab hdr: slide renditions failed — %@", String(describing: error))
                renderer?.setSlideGain(nil, top: 1)
            }
        }
    }

    func refreshHDR() {
        refreshSlideGain()
        guard recipe.hdr == true, editingPhotoID != nil else {
            renderer?.setHDR(nil)
            if hdrAnswer != nil { hdrAnswer = nil }
            return
        }
        guard let engine = self.engine else { return }
        Task { @MainActor in
            let answer: HDRSessionCurve.Answer
            do {
                let json = try await engine.perform { try engine.hdrCurve() }
                answer = .curve(try HDRSessionCurve.parse(json))
            } catch {
                answer = .refused(String(describing: error))
                NSLog("SpektraLab hdr: no curve — %@", String(describing: error))
            }
            guard recipe.hdr == true else { return }
            hdrAnswer = answer
            renderer?.setHDR(answer.curve?.tables)
            if let c = answer.curve { NSLog("SpektraLab hdr: %@", c.said.description) }
        }
    }

    // MARK: - Layer 2 (后期)


    var previewAdjustments: Adjustments { adjustments }

    /// The print's newest texture; the canvas takes it unless the original is held up.
    func show(_ texture: MTLTexture?) {
        printTexture = texture
        guard !showingOriginal else { return }
        renderer?.setTexture(texture)
        renderedTexture = texture
        refreshHistogram()
    }

    // MARK: - histogram (⋯ › 直方图)


    static let histogramKey = "SpektraLab.showHistogram"

    /// Counts the canvas's picture again, one count at a time (a drag's renders coalesce into the last).
    func refreshHistogram() {
        guard UserDefaults.standard.bool(forKey: Self.histogramKey), let texture = renderedTexture else {
            if histogram != nil { histogram = nil }
            return
        }
        if histogramBusy { histogramAgain = true; return }
        if histogramQueue == nil { histogramQueue = texture.device.makeCommandQueue() }
        guard let queue = histogramQueue else { return }
        histogramBusy = true
        Task { @MainActor in
            let counted = await TextureHistogram.compute(texture, queue: queue)
            histogram = counted
            histogramBusy = false
            if histogramAgain { histogramAgain = false; refreshHistogram() }
        }
    }

    /// The imported file as the system decodes it, sRGB, long edge 2048.
    /// shortcut: decoded on the main thread at first press (a hitch on big RAWs); move off-main if it bothers.
    func makeOriginalTexture() -> MTLTexture? {
        func fail(_ why: String) -> MTLTexture? { NSLog("SpektraLab original: FAILED %@", why); return nil }
        guard let originalData else { return fail("no original data") }
        guard let device = renderer?.device else { return fail("no canvas device") }
        guard let space = Layer2Renderer.previewSpace as CGColorSpace? else { return fail("no colour space") }
        // ImageIO's quick thumbnail first; a RAW it cannot develop (nil, its tiny embedded preview, or black — a RAW
        // shared in from another app's camera showed nothing) goes the way 无胶片 does: Core Image, then LibRaw.
        let quick = CGImageSourceCreateWithData(originalData as CFData, nil).flatMap { src in
            CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                                         kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary)
        }
        let isRAW = originalTypeHint?.conforms(to: .rawImage) == true
        let usable = quick.flatMap { q -> CGImage? in
            guard isRAW else { return q }
            return max(q.width, q.height) >= 1024 && !ImageDecoder.isBlack(CIImage(cgImage: q)) ? q : nil
        }
        let picture: CGImage
        if let usable {
            guard let cut = crop.isIdentity ? usable : crop.render(usable, space: space) else { return fail("no crop") }
            picture = cut
        } else {
            NSLog("SpektraLab original: ImageIO gave %@, developing it instead", quick == nil ? "nothing" : "a preview")
            do {
                picture = try Self.plainPicture(originalData, maxLongEdge: 2048, crop: crop.isIdentity ? nil : crop,
                                                space: space, typeHint: originalTypeHint)
            } catch { return fail("develop: \(error)") }
        }
        guard let image = Optional(picture),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return fail("no bitmap context") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: image.width,
                                                         height: image.height, mipmapped: false)
        guard let bytes = context.data, let texture = device.makeTexture(descriptor: d) else { return fail("no texture") }
        texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0,
                        withBytes: bytes, bytesPerRow: image.width * 4)
        NSLog("SpektraLab original: texture %dx%d", image.width, image.height)
        return texture
    }
}
