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
/// uninterrupted job with `perform`, and the C calls are synchronous. `developPart` alone opens a second session, for the
/// length of its call.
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
        // Its direct passes and quick blurs want thread groups of 32 KB; before them it took a film's steps one by one, and still can.
        if Older.smallGPU { setenv("SPK_BLUR_EXACT", "1", 1) }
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
        stopParts()
        return try await withCheckedThrowingContinuation { done in
            queue.async { autoreleasepool { done.resume(with: Result { try GPUWork.run(job) }) } }
        }
    }

    /// Whether the big planes of the renders that follow go in files, which are not charged to the memory jetsam
    /// counts (the app's engine patch, `SPEKTRALAB_POOL_FILES`). They stay in the pool until `trimPool`.
    var planesInFiles = false {
        didSet {
            if planesInFiles { setenv("SPEKTRALAB_POOL_FILES", "1", 1) } else { unsetenv("SPEKTRALAB_POOL_FILES") }
        }
    }

    /// Frees pooled GPU buffers nothing holds (`spk_trim_pool`); results and the open session are kept.
    @discardableResult
    func trimPool(keepBytes: Int = 0) -> Int { Int(spk_trim_pool(engine, keepBytes)) }

    /// What the engine holds: the pool, the planes in files and the rest, in MB (DEBUG logs).
    func memoryReport() -> String {
        guard let text = spk_memory_report(engine), let root = try? JSONSerialization.jsonObject(with: Data(bytes: text, count: strlen(text))) as? [String: Any],
              let pool = root["pool"] as? [String: Any], let kept = root["persistent"] as? [String: Any] else { return "no report" }
        func mb(_ d: [String: Any], _ key: String) -> Int { Int((d[key] as? Double ?? 0) / 1_048_576) }
        return "pool \(mb(pool, "total_bytes")) MB in \(Int(pool["buffers"] as? Double ?? 0)), frame high water \(mb(pool, "frame_high_water_bytes")); "
            + "kept \(mb(kept, "bytes")) MB, of it in files \(mb(kept, "file_backed_bytes")), source \(mb(kept, "source_bytes")), negatives \(mb(kept, "cached_negative_bytes"))"
    }

    /// The last render's slowest nodes, in ms (DEBUG logs; empty unless `SPEKTRALAB_NODE_TIMINGS` is set at launch).
    func nodeTimings(_ count: Int = 12) -> String {
        guard let session else { return "" }
        var reply: UnsafeMutablePointer<CChar>?
        guard spk_progress(session, nil, &reply) == 0, let text = take(reply),
              let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let nodes = root["node_times"] as? [String: Double] else { return "" }
        return nodes.sorted { $0.value > $1.value }.prefix(count).map { "\($0.key) \(Int($0.value))" }.joined(separator: ", ")
    }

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
        placed = [:]
        try solve()
        guard placement, let fit = try latitudeFit() else { return }
        placed = fit
        try setParams(fit)
        try solve()
    }

    /// The fit the open photo is placed by; empty: none.
    private var placed: [String: ParamValue] = [:]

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

    /// Where the pictures lie on the film edge's print as last rendered: four corners each, 0…1 of the print from its
    /// top left. None without the film edge.
    func gates() throws -> [[CGPoint]] {
        let session = try open()
        var reply: UnsafeMutablePointer<CChar>?
        try check(spk_overscan_geometry(session, &reply))
        guard let text = take(reply), let answer = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw failure() }
        return (answer["gates"] as? [[Double]] ?? []).filter { $0.count == 8 }.map { q in
            stride(from: 0, to: 8, by: 2).map { CGPoint(x: q[$0], y: q[$0 + 1]) }
        }
    }

    // MARK: - a part of the frame

    private let partLock = NSLock()
    /// The jobs asked of the engine, and the session a part is being developed on, for `spk_cancel` from another thread.
    private var jobs = 0
    private var partSession: OpaquePointer?

    /// A part gives way to every other job: the one being developed stops, one still waiting never starts.
    func stopParts() {
        partLock.withLock {
            jobs += 1
            if let partSession { spk_cancel(partSession, nil) }
        }
    }

    /// Develops a part of a frame at its full size as the open photo was last developed, on a session of its own: the
    /// open one stays as it is. `keep`: the part, in the frame's pixels; nil: all of it, for a look that reads the whole
    /// frame. `pixels` hands over the rectangle the engine asks for (RGB floats, tightly packed, on its device). `rows`:
    /// the result as a source for 后期, else a texture.
    /// Nil: this look cannot be developed in parts. Throws `CancellationError` when another job stopped it.
    func developPart(of frame: (width: Int, height: Int), keep: PixelBox?, params delta: [String: ParamValue], rows: Bool,
                     pixels: @escaping @Sendable (PixelBox) throws -> MTLBuffer) async throws -> EnginePart? {
        let turn = partLock.withLock { jobs }
        return try await withCheckedThrowingContinuation { done in
            queue.async {
                autoreleasepool {
                    done.resume(with: Result {
                        try GPUWork.run { try self.part(of: frame, keep: keep, params: delta, rows: rows, turn: turn, pixels: pixels) }
                    })
                }
            }
        }
    }

    private func part(of frame: (width: Int, height: Int), keep: PixelBox?, params delta: [String: ParamValue], rows: Bool,
                      turn: Int, pixels: (PixelBox) throws -> MTLBuffer) throws -> EnginePart? {
        func goOn(_ session: OpaquePointer? = nil) throws {
            try partLock.withLock {
                guard jobs == turn else { throw CancellationError() }
                partSession = session
            }
        }
        try goOn()
        let wire = try json(settled(delta))
        var box = PixelBox(x: 0, y: 0, width: frame.width, height: frame.height), region = spk_region()
        if let keep {
            // The rectangle the part's blurs reach for, asked of a session of a few pixels: a refusal costs nothing.
            guard let few = device.makeBuffer(length: 16 * 16 * 12, options: .storageModeShared) else { throw failure() }
            let planner = try open(few, width: 16, height: 16, wire: wire)
            defer { spk_session_release(planner) }
            (region.keep_x, region.keep_y) = (UInt32(keep.x), UInt32(keep.y))
            (region.keep_width, region.keep_height) = (UInt32(keep.width), UInt32(keep.height))
            region.seed = 1                     // one grain for every part of the picture
            let status = spk_region_plan(planner, UInt32(frame.width), UInt32(frame.height), &region, nil)
            guard status == 0 else {
                if String(cString: spk_last_error(engine)).hasPrefix("region: ") { return nil }
                throw failure(status)
            }
            box = PixelBox(x: Int(region.x), y: Int(region.y), width: Int(region.width), height: Int(region.height))
        }
        let edge = delta["overscan_active"] == .bool(true)
        let memory = ExportMemory.now(original: box.width * box.height, print: box.width * box.height * (edge ? 3 : 2) / 2,
                                      filmEdge: edge, keepInMemory: true)
        guard memory.share >= 1 else { throw EngineError.failed(status: -3, message: "no memory for \(box.width) x \(box.height)") }
        let session = try open(pixels(box), width: box.width, height: box.height, wire: wire)
        defer {
            partLock.withLock { partSession = nil }
            spk_session_release(session)
            planesInFiles = false
            trimPool(keepBytes: 256 << 20)
        }
        planesInFiles = memory.files
        if keep != nil { try check(spk_set_region(session, &region)) }
        try goOn(session)
        var result = spk_result()
        let status = spk_render(session, "full", &result)
        if Int(status) == Int(SPK_ERR_CANCELLED) { throw CancellationError() }
        try check(status)
        let ms = result.elapsed_ms
        guard let picture = try rows ? .rows(source(&result)) : texture(&result).map(EnginePart.Picture.texture) else {
            throw EngineError.failed(status: -5, message: "the part came back without a picture")
        }
        return EnginePart(picture: picture, developed: box.width * box.height, elapsedMs: ms)
    }

    // MARK: - a video's frames

    /// One frame of a video, whole, on a session of its own: the open photo stays as it is. Its grain is another one every
    /// time, as on film. `params` is complete: nothing is metered or solved.
    func developFrame(_ pixels: MTLBuffer, width: Int, height: Int, params delta: [String: ParamValue]) async throws -> Layer2Source {
        nonisolated(unsafe) let pixels = pixels
        return try await withCheckedThrowingContinuation { done in
            queue.async {
                autoreleasepool {
                    done.resume(with: Result {
                        try GPUWork.run {
                            let memory = ExportMemory.now(original: width * height, print: width * height, filmEdge: false, keepInMemory: true)
                            guard memory.share >= 1 else { throw EngineError.failed(status: -3, message: "no memory for \(width) x \(height)") }
                            let session = try self.open(pixels, width: width, height: height, wire: try self.json(delta))
                            self.planesInFiles = memory.files
                            defer { spk_session_release(session); self.planesInFiles = false }
                            var result = spk_result()
                            try self.check(spk_render(session, "full", &result))
                            return try self.source(&result)
                        }
                    })
                }
            }
        }
    }

    /// `delta` with what the open photo's develop worked out from its whole frame set as parameters — the metered
    /// exposure, 自动置位's fit: a part of the frame cannot work them out.
    private func settled(_ delta: [String: ParamValue]) -> [String: ParamValue] {
        var d = delta.merging(placed) { $1 }
        var reply: UnsafeMutablePointer<CChar>?
        guard d["auto_exposure"] == .bool(true), let session, spk_progress(session, nil, &reply) == 0, let text = take(reply),
              let last = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let ev = last["auto_exposure_ev"] as? Double else { return d }
        let key = FilmParam.exposureCompensation.key
        d["auto_exposure"] = .bool(false)
        d[key] = .number((d[key]?.doubleValue ?? 0) + ev)
        return d
    }

    private func open(_ pixels: MTLBuffer, width: Int, height: Int, wire: String) throws -> OpaquePointer {
        var image = spk_device_image(buffer: Unmanaged.passUnretained(pixels).toOpaque(), width: UInt32(width), height: UInt32(height), channels: 3)
        guard let session = spk_open_device(engine, &image, wire, nil) else { throw failure() }
        return session
    }

    /// The result's rows, copied and tightly packed; the result is freed.
    private func source(_ result: inout spk_result) throws -> Layer2Source {
        defer { spk_result_free(&result) }
        let (width, height) = (Int(result.width), Int(result.height))
        guard let rows = result.rgba16, let out = device.makeBuffer(length: width * height * 8, options: .storageModeShared) else {
            throw EngineError.failed(status: -3, message: "no memory for the part's rows")
        }
        for y in 0..<height {
            (out.contents() + y * width * 8).copyMemory(from: rows + y * Int(result.row_stride_px) * 4, byteCount: width * 8)
        }
        return Layer2Source(buffer: out, width: width, height: height)
    }

    // MARK: - rendering

    /// Renders a tier ("live", "preview", "full") into a texture the caller owns. `reprint` reuses the cached
    /// negative and reruns only the print.
    func render(tier: String = "live", reprint: Bool = true) throws -> RenderResult {
        var result = try run(tier: tier, reprint: reprint)
        let texture = texture(&result)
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

    /// The result's texture, the caller's from now on.
    private func texture(_ result: inout spk_result) -> MTLTexture? {
        #if targetEnvironment(simulator)
        defer { spk_result_free(&result) }
        return simulatorTexture(result)             // no texture over a shared buffer there (engine patch)
        #else
        // It came back +1; freeing the result as well would free it twice.
        return result.texture.map { Unmanaged<MTLTexture>.fromOpaque($0).takeRetainedValue() }
        #endif
    }

    #if targetEnvironment(simulator)
    private func simulatorTexture(_ result: spk_result) -> MTLTexture? {
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Unorm, width: Int(result.width),
                                                             height: Int(result.height), mipmapped: false)
        guard let rows = result.rgba16, let texture = MTLCreateSystemDefaultDevice()?.makeTexture(descriptor: shape) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, shape.width, shape.height), mipmapLevel: 0, withBytes: rows,
                        bytesPerRow: Int(result.row_stride_px) * 8)
        return texture
    }
    #endif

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

/// A part as `developPart` returns it.
struct EnginePart: @unchecked Sendable {
    enum Picture: @unchecked Sendable { case rows(Layer2Source), texture(MTLTexture) }
    let picture: Picture
    /// The pixels developed for it, those its blurs reach for included.
    let developed: Int
    let elapsedMs: Double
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
