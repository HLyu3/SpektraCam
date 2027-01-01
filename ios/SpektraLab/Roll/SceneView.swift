//  SceneView.swift — a page's 3D scene on the screen.
//
//  An ARView of our own and not a RealityView: SwiftUI keeps a page that was touched for some 5 s after it has left, its RealityView went on
//  drawing where nobody sees it, and the next page's scene stood black until it had gone. This one stops as it leaves the window.

import Combine
import RealityKit
import SwiftUI

struct SceneView: UIViewRepresentable {
    /// A page waits this long with building its scene: that takes the main thread, and the page is still fading to black.
    static let pageUp = Duration.seconds(0.3)

    /// Nil until it is built.
    let world: Entity?
    let tick: (Double) -> Void

    func makeUIView(context: Context) -> Host { Host() }
    func updateUIView(_ host: Host, context: Context) { if let world { host.show(world, tick) } }

    final class Host: UIView {
        private var view: ARView?
        private var clock: (any Cancellable)?

        func show(_ world: Entity, _ tick: @escaping (Double) -> Void) {
            guard view == nil, window != nil else { return }
            let v = ARView(frame: bounds, cameraMode: .nonAR, automaticallyConfigureSession: false)
            v.environment.background = .color(.black)
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            let anchor = AnchorEntity(world: .zero)
            anchor.addChild(world); v.scene.addAnchor(anchor)
            clock = v.scene.subscribe(to: SceneEvents.Update.self) { tick($0.deltaTime) }
            addSubview(v); view = v
            // Out of the black once its first pictures are drawn. By UIKit, which goes on however busy the main thread is.
            v.alpha = 0
            UIView.animate(withDuration: 0.6, delay: 0.1, options: [.curveEaseOut, .allowUserInteraction]) { v.alpha = 1 }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window == nil, let v = view else { return }
            clock?.cancel(); clock = nil
            v.scene.anchors.removeAll()
            v.removeFromSuperview(); view = nil
        }
    }
}
