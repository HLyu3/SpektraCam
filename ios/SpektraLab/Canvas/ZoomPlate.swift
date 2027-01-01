//  ZoomPlate.swift — the open photo at full size, kept while the editor is zoomed in: the part on screen is developed
//  from it (`ViewModel+Zoom`). In a mapped file with no name: a 48 MP photo is 290 MB, and a file's pages are not charged
//  to the app's memory; the file goes with the plate.

import Accelerate
import CoreGraphics
import Foundation
import Metal

final class ZoomPlate: @unchecked Sendable {
    let width: Int
    let height: Int
    /// Scene-linear RGB half floats, as the engine takes them; or the finished picture (无胶片), RGBA of 16 bits.
    private let finished: Bool
    private let bytes: UnsafeMutableRawPointer
    private let length: Int
    private var rowBytes: Int { width * (finished ? 8 : 6) }

    private init(width: Int, height: Int, finished: Bool) throws {
        self.width = width
        self.height = height
        self.finished = finished
        length = width * height * (finished ? 8 : 6)
        var name = Array((NSTemporaryDirectory() + "plate-XXXXXX").utf8CString)
        let file = mkstemp(&name)
        guard length > 0, file >= 0 else { throw DecodeError.unreadable("no file for the full-size photo") }
        unlink(name)
        defer { close(file) }
        guard ftruncate(file, off_t(length)) == 0,
              let map = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0), map != MAP_FAILED else {
            throw DecodeError.unreadable("no room for the full-size photo")
        }
        bytes = map
    }

    deinit { munmap(bytes, length) }

    convenience init(_ frame: DecodedFrame) throws {
        try self.init(width: frame.width, height: frame.height, finished: false)
        frame.pixels.withUnsafeBufferPointer { pixels in
            var from = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: pixels.baseAddress), height: vImagePixelCount(height),
                                     width: vImagePixelCount(width * 3), rowBytes: width * 12)
            var to = vImage_Buffer(data: bytes, height: vImagePixelCount(height), width: vImagePixelCount(width * 3), rowBytes: rowBytes)
            _ = vImageConvert_PlanarFtoPlanar16F(&from, &to, vImage_Flags(kvImageNoFlags))
        }
    }

    convenience init(_ picture: CGImage, space: CGColorSpace) throws {
        try self.init(width: picture.width, height: picture.height, finished: true)
        guard let context = Layer2Renderer.context(bytes, width: width, height: height, space: space) else {
            throw DecodeError.unreadable("the full-size photo could not be drawn")
        }
        context.interpolationQuality = .none
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// `ExportWriter.mosaic` of a whole photo, for one only LibRaw decodes.
    func mosaic() throws -> ZoomPlate {
        let t = ExportWriter.tile, n = ExportWriter.tilesAcross, pixel = rowBytes / width
        guard width * height > ExportWriter.wholePixels, min(width, height) > t else { return self }
        let out = try ZoomPlate(width: t * n, height: t * n, finished: finished)
        for j in 0..<n {
            let y = Int(ExportWriter.tileStart(j, of: CGFloat(height)))
            for i in 0..<n {
                let x = Int(ExportWriter.tileStart(i, of: CGFloat(width)))
                for row in 0..<t {
                    memcpy(out.bytes + (j * t + row) * out.rowBytes + i * t * pixel, bytes + (y + row) * rowBytes + x * pixel, t * pixel)
                }
            }
        }
        return out
    }

    /// `box` of the photo at one `step`th of its size, each pixel the mean of step × step: RGB floats, tightly packed, for
    /// the engine, or the finished picture's RGBA.
    func read(_ box: PixelBox, step: Int) throws -> MTLBuffer {
        guard let reader = Reader.shared else { throw Layer2Renderer.Failure.gpu("the full-size photo cannot be read") }
        // Only the pages of the rows read are handed to the GPU.
        let page = Int(getpagesize())
        let first = box.y * step * rowBytes / page * page
        let last = min((((box.y + box.height) * step * rowBytes + page - 1) / page) * page, (length + page - 1) / page * page)
        guard box.x >= 0, box.y >= 0, (box.x + box.width) * step <= width, (box.y + box.height) * step <= height, last > first,
              let rows = reader.device.makeBuffer(bytesNoCopy: bytes + first, length: last - first, options: .storageModeShared, deallocator: nil),
              let out = reader.device.makeBuffer(length: box.width * box.height * (finished ? 8 : 12), options: .storageModeShared),
              let commands = reader.queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
            throw Layer2Renderer.Failure.memory("no memory for a part of \(box.width) x \(box.height)")
        }
        let pipeline = finished ? reader.picture : reader.scene
        var part = Part(first: Int32(-(first / 2)), row: UInt32(rowBytes / 2), x: UInt32(box.x), y: UInt32(box.y),
                        step: UInt32(step), width: UInt32(box.width))
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(rows, offset: 0, index: 0)
        encoder.setBuffer(out, offset: 0, index: 1)
        encoder.setBytes(&part, length: MemoryLayout<Part>.stride, index: 2)
        encoder.cover(box.width, box.height, by: pipeline)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw Layer2Renderer.Failure.gpu("the full-size photo could not be read: \(error.localizedDescription)") }
        return out
    }

    /// `PlatePart` in `Canvas.metal`.
    private struct Part { var first: Int32; var row: UInt32; var x: UInt32; var y: UInt32; var step: UInt32; var width: UInt32 }

    private struct Reader: @unchecked Sendable {
        let device: MTLDevice, queue: MTLCommandQueue, scene: MTLComputePipelineState, picture: MTLComputePipelineState
        static let shared: Reader? = {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
                  let library = try? device.makeDefaultLibrary(bundle: .main),
                  let scene = library.makeFunction(name: "plateFrame").flatMap({ try? device.makeComputePipelineState(function: $0) }),
                  let picture = library.makeFunction(name: "platePicture").flatMap({ try? device.makeComputePipelineState(function: $0) })
            else { return nil }
            return Reader(device: device, queue: queue, scene: scene, picture: picture)
        }()
    }
}
