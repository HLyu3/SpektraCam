//  PrintFace.swift — the paper's face while it is developed: white, then the picture coming out of it, the shadows first.
//  Drawn on the GPU into the one texture the sheet wears.

import CoreImage
import CoreImage.CIFilterBuiltins
import Metal
import RealityKit

@available(iOS 18.0, *)
@MainActor
final class PrintFace {
    static let dots = 6                                     // a millimetre
    let texture: TextureResource
    private let low: LowLevelTexture, queue: MTLCommandQueue, context: CIContext
    private var picture: CIImage?
    private var shown = -1.0
    private let sheet: CGRect, inner: CGRect

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let q = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
        let s = Darkroom.sheet * Float(Self.dots), p = Darkroom.picture * Float(Self.dots)
        sheet = CGRect(x: 0, y: 0, width: Int(s.x), height: Int(s.y))
        inner = sheet.insetBy(dx: CGFloat(s.x - p.x) / 2, dy: CGFloat(s.y - p.y) / 2)
        queue = q
        context = CIContext(mtlCommandQueue: q, options: [.cacheIntermediates: false])
        low = try LowLevelTexture(descriptor: .init(pixelFormat: .rgba16Float, width: Int(sheet.width), height: Int(sheet.height), mipmapLevelCount: 1, textureUsage: [.shaderRead, .shaderWrite, .renderTarget]))
        texture = try TextureResource(from: low)
        show(0)
    }

    /// Blank paper; `picture`, once there is one, lies on it as it lies on the film: on its side if it was taken upright.
    func expose(_ p: CGImage?) {
        picture = p.map { cg in
            var i = CIImage(cgImage: cg)
            if cg.width < cg.height { i = i.oriented(.left) }
            let k = max(inner.width / i.extent.width, inner.height / i.extent.height)
            i = i.transformed(by: CGAffineTransform(translationX: -i.extent.midX, y: -i.extent.midY).concatenating(CGAffineTransform(scaleX: k, y: k)).concatenating(CGAffineTransform(translationX: inner.midX, y: inner.midY)))
            // A colour outside sRGB has nothing, or less, in one of its channels: that one would be there at once.
            let c = CIFilter.colorClamp(); c.inputImage = i.cropped(to: inner); c.minComponents = CIVector(x: 0.004, y: 0.004, z: 0.004, w: 0)
            return c.outputImage ?? i
        }
        shown = -1
    }

    /// How far it has come out, 0…1.
    func show(_ share: Double) {
        guard abs(share - shown) > 0.002 || share == 1 && shown != 1, let buffer = queue.makeCommandBuffer() else { return }
        shown = share
        let paper = CIImage(color: CIColor(red: 0.93, green: 0.925, blue: 0.91)).cropped(to: sheet)
        var out = paper
        if let picture, share > 0 {
            let g = CIFilter.gammaAdjust(); g.inputImage = picture; g.power = Float(pow(share, 1.7))
            if let i = g.outputImage { let m = CIFilter.multiplyCompositing(); m.inputImage = i; m.backgroundImage = paper; out = m.outputImage?.cropped(to: sheet) ?? paper }
        }
        // Core Image counts its rows from below.
        out = out.transformed(by: CGAffineTransform(scaleX: 1, y: -1).concatenating(CGAffineTransform(translationX: 0, y: sheet.height)))
        context.render(out, to: low.replace(using: buffer), commandBuffer: buffer, bounds: sheet, colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!)
        buffer.commit()
    }
}
