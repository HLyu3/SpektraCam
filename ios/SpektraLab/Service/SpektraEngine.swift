//  SpektraEngine.swift — the app's handle on the film engine.
//
//  The engine is upstream SpektraLab's C++, compiled into the app and reached through its C header
//  (`engine/include/spektralab/spk_engine.h`). The header's rules, kept here:
//  · every call returns a status (or NULL) and leaves its message in `spk_last_error`, which is per thread — so
//    every call runs on one serial queue and reads its error right after;
//  · parameters cross as JSON objects;
//  · strings the engine returns are freed with `spk_string_free`; a result's texture comes back +1, and a result
//    whose rows are used is freed with `spk_result_free` once nothing reads them.

import Foundation
import Metal
import CoreGraphics

enum EngineError: LocalizedError {
    case failed(status: Int32, message: String)
    case noResources(String)
    case noDevice

    var errorDescription: String? {
        switch self {
        case .failed(let status, let message): message.isEmpty ? "engine error \(status)" : "engine error \(status): \(message)"
        case .noResources(let path): "the engine's resources are missing at \(path)"
        case .noDevice: "this device has no Metal device"
        }
    }
}

/// One engine and the one photo open on it. Not an actor: a caller groups `open`, `solve` and `render` into one
/// uninterrupted job with `perform`, and the C calls are synchronous.
final class SpektraEngine: @unchecked Sendable {
    let device: MTLDevice
    let resources: URL
    private let engine: OpaquePointer
    private var session: OpaquePointer?
    private let queue = DispatchQueue(label: "app.spektralab.engine", qos: .userInitiated)

    init(device: MTLDevice, resources: URL? = nil) throws {
        let folder = resources ?? Self.defaultResources()
        guard FileManager.default.fileExists(atPath: folder.appending(path: EngineAssets.marker).path) else {
            throw EngineError.noResources(folder.path)
        }
        guard let engine = spk_engine_create(folder.path, Unmanaged.passUnretained(device).toOpaque()) else {
            // An engine that never came up has its error under the NULL handle.
            throw EngineError.failed(status: -1, message: String(cString: spk_last_error(nil)))
        }
        self.device = device
        self.resources = folder
        self.engine = engine
    }

    deinit {
        if let session { spk_session_release(session) }   // before the engine that made it
        spk_engine_destroy(engine)
    }

    /// Runs `job` on the engine's queue. The pool drains metal-cpp's autoreleased objects per job: a full-size
    /// export otherwise keeps them until the main run loop drains.
    func perform<T: Sendable>(_ job: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            queue.async { autoreleasepool { done.resume(with: Result(catching: job)) } }
        }
    }

    /// Frees pooled GPU buffers nothing holds (`spk_trim_pool`); results and the open session are kept.
    @discardableResult
    func trimPool(keepBytes: Int = 0) -> Int { Int(spk_trim_pool(engine, keepBytes)) }

    // MARK: - the open photo

    /// Opens a decoded frame (float RGB, top row first), replacing the photo open before. `delta` is applied on
    /// open, so the first render already has its film and paper. The engine copies the pixels.
    @discardableResult
    func open(pixels: EnginePixels, params delta: [String: ParamValue] = [:]) throws -> OpenReply {
        if let session { spk_session_release(session) }
        session = nil
        var image = spk_image(data: pixels.data, width: UInt32(pixels.width), height: UInt32(pixels.height), channels: 3)
        var reply: UnsafeMutablePointer<CChar>?
        let opened = try json(delta).withCString { delta in spk_open(engine, &image, delta, &reply) }
        guard let opened else { throw failure() }
        session = opened
        return try Self.decode(OpenReply.self, from: take(reply))
    }

    /// Applies a parameter delta to the open photo.
    func setParams(_ delta: [String: ParamValue]) throws {
        let session = try open()
        var reply: UnsafeMutablePointer<CChar>?
        try check(json(delta).withCString { spk_set_params(session, $0, &reply) })
        _ = take(reply)
    }

    /// Solves the enlarger's exposure and filter pack. Must run before the first render, or the print is made with
    /// default exposure and its highlights blow out.
    func solve(target: String = "both") throws {
        let session = try open()
        var reply: UnsafeMutablePointer<CChar>?
        try check(target.withCString { spk_solve(session, $0, &reply) })
        _ = take(reply)
    }

    /// Solves the print; with `placement` (自动置位), then places the scene in the film's latitude with the engine's
    /// own fit (`spk_scene_latitude`) and solves again.
    func solve(placement: Bool) throws {
        try solve()
        guard placement, let fit = try latitudeFit() else { return }
        try setParams(fit)
        try solve()
    }

    /// The engine's Scene Latitude fit as the delta that commits it; nil when it has none.
    private func latitudeFit() throws -> [String: ParamValue]? {
        let session = try open()
        var reply: UnsafeMutablePointer<CChar>?
        guard spk_scene_latitude(session, nil, &reply) == 0, let text = take(reply) else { return nil }
        struct Fit: Decodable {
            struct Inner: Decodable { let params_delta: [String: ParamValue]? }
            let params_delta: [String: ParamValue]?
            let fit: Inner?
        }
        // ParamValue decodes a JSON number as a number, never a bool: the engine refuses a bool for a float key.
        let fit = try? JSONDecoder().decode(Fit.self, from: Data(text.utf8))
        let delta = fit?.params_delta ?? fit?.fit?.params_delta ?? [:]
        return delta.isEmpty ? nil : delta
    }

    /// Enable HDR's gain curve for the open photo (`spk_session_hdr_curve`), as JSON for `HDRSessionCurve.parse`.
    func hdrCurve(headroom: Double = HDRSessionCurve.headroom) throws -> String {
        let session = try open()
        var reply: UnsafeMutablePointer<CChar>?
        try check(HDRSessionCurve.request(headroom: headroom).withCString { spk_session_hdr_curve(session, $0, &reply) })
        guard let text = take(reply) else { throw failure() }
        return text
    }

    // MARK: - rendering

    /// Renders a tier ("live", "preview", "full") into a texture the caller owns. `reprint` reuses the cached
    /// negative and reruns only the print.
    func render(tier: String = "live", reprint: Bool = true) throws -> RenderResult {
        var result = try run(tier: tier, reprint: reprint)
        // The texture came back +1 and is ours now; freeing the result as well would free it twice.
        let texture = result.texture.map { Unmanaged<MTLTexture>.fromOpaque($0).takeRetainedValue() }
        let id = withUnsafeBytes(of: &result.progress_id) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        return RenderResult(texture: texture, width: Int(result.width), height: Int(result.height),
                            elapsedMs: result.elapsed_ms, progressID: id)
    }

    /// Renders a tier into a 16-bit CGImage that reads the engine's own rows (no copy); the result is freed when
    /// Core Graphics lets go of the image. `colorSpace` tags the pixels with the space the session encoded into
    /// (`output_color_space`); nil = the preview's Display P3.
    func renderBitmap(tier: String = "full", reprint: Bool = false, colorSpace: CGColorSpace? = nil) throws -> RenderedBitmap {
        let rows = EngineRows(try run(tier: tier, reprint: reprint))
        guard let image = rows.image(space: colorSpace ?? Layer2Renderer.previewSpace) else {
            throw EngineError.failed(status: -1, message: String(localized: "引擎没有返回可导出的图像"))
        }
        return RenderedBitmap(cgImage: image, width: image.width, height: image.height, elapsedMs: rows.result.elapsed_ms)
    }

    private func run(tier: String, reprint: Bool) throws -> spk_result {
        let session = try open()
        var result = spk_result()
        try check(tier.withCString { reprint ? spk_reprint(session, $0, &result) : spk_render(session, $0, &result) })
        return result
    }

    // MARK: - plumbing

    private func open() throws -> OpaquePointer {
        guard let session else { throw EngineError.failed(status: -1, message: "no photo is open") }
        return session
    }

    private func failure(_ status: Int32 = -1) -> EngineError {
        .failed(status: status, message: String(cString: spk_last_error(engine)))
    }

    private func check(_ status: spk_status) throws {
        if status != 0 { throw failure(status) }
    }

    /// Takes a string the engine allocated and frees it.
    private func take(_ text: UnsafeMutablePointer<CChar>?) -> String? {
        guard let text else { return nil }
        defer { spk_string_free(text) }
        return String(cString: text)
    }

    private func json(_ delta: [String: ParamValue]) throws -> String {
        String(decoding: try JSONEncoder().encode(delta), as: UTF8.self)
    }

    private static func decode<T: Decodable>(_: T.Type, from text: String?) throws -> T {
        guard let text else { throw EngineError.failed(status: -1, message: "the engine sent no reply") }
        do { return try JSONDecoder().decode(T.self, from: Data(text.utf8)) } catch {
            throw EngineError.failed(status: -1, message: "unreadable reply: \(text.prefix(300))")
        }
    }
}

/// A render result whose rows a CGImage reads; `spk_result_free` runs when the last reader is gone.
private final class EngineRows {
    var result: spk_result
    init(_ result: spk_result) { self.result = result }
    deinit { spk_result_free(&result) }

    func image(space: CGColorSpace) -> CGImage? {
        guard let rows = result.rgba16, result.width > 0, result.height > 0, result.row_stride_px >= result.width
        else { return nil }
        let rowBytes = Int(result.row_stride_px) * 8
        let held = Unmanaged.passRetained(self)
        guard let provider = CGDataProvider(dataInfo: held.toOpaque(), data: rows, size: rowBytes * Int(result.height),
                                            releaseData: { info, _, _ in
                                                if let info { Unmanaged<EngineRows>.fromOpaque(info).release() }
                                            })
        else { held.release(); return nil }
        return CGImage(width: Int(result.width), height: Int(result.height), bitsPerComponent: 16, bitsPerPixel: 64,
                       bytesPerRow: rowBytes, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue
                                                | CGBitmapInfo.byteOrder16Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// A decoded frame for `open`: float RGB, three channels, top row first, tightly packed.
struct EnginePixels {
    let data: UnsafePointer<Float>
    let width: Int
    let height: Int
}

struct RenderResult: @unchecked Sendable {
    let texture: MTLTexture?
    let width: Int
    let height: Int
    let elapsedMs: Double
    let progressID: String
}

struct RenderedBitmap: @unchecked Sendable {
    let cgImage: CGImage
    let width: Int
    let height: Int
    let elapsedMs: Double
}

/// The part of `spk_open`'s reply the app reads: the frame's size.
struct OpenReply: Decodable, Sendable {
    struct Meta: Decodable, Sendable { let width: Int?; let height: Int? }
    let meta: Meta?
}
