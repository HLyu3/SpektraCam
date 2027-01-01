//  MetalCanvas.swift — the editor's picture view: an MTKView that draws with `CanvasRenderer` only when asked.

import SwiftUI
import MetalKit

struct MetalCanvas: UIViewRepresentable {
    /// Half floats on an extended layer, so Enable HDR can go past white.
    static let pixelFormat = MTLPixelFormat.rgba16Float

    let renderer: CanvasRenderer?
    /// What the renderer has been given (`ViewModel.show`) and the develop it is of: a change here is what has SwiftUI draw again.
    let texture: MTLTexture?
    let develop: String
    let zoom: CGFloat
    let pan: CGSize

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer?.device)
        view.colorPixelFormat = Self.pixelFormat
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.delegate = context.coordinator
        view.backgroundColor = .black
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        // Display P3, as the preview session renders; extended for HDR's values past white.
        if let layer = view.layer as? CAMetalLayer {
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedDisplayP3)
            layer.wantsExtendedDynamicRangeContent = true
        }
        renderer?.redraw = { [weak view] in view?.setNeedsDisplay() }
        renderer?.view = view
        return view
    }

    /// An MTKView has no size of its own: take the whole proposal, or it collapses to nothing.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MTKView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }

    func updateUIView(_ view: MTKView, context: Context) {
        renderer?.setViewport(zoom: zoom, pan: pan)
        view.setNeedsDisplay()
    }

    func makeCoordinator() -> Coordinator { Coordinator(renderer: renderer) }

    final class Coordinator: NSObject, MTKViewDelegate {
        weak var renderer: CanvasRenderer?
        init(renderer: CanvasRenderer?) { self.renderer = renderer }
        // The area changed (deck shown / hidden): draw again at the new shape, or the old frame stays stretched.
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }
        func draw(in view: MTKView) { MainActor.assumeIsolated { renderer?.draw(in: view) } }
    }
}
