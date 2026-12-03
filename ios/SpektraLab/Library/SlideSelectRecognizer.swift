//  SlideSelectRecognizer.swift — slide-to-select on the wall (UIKit pan recognizer with edge auto-scroll), and the
//  selection bar's `BarTile`. Split out of PhotoLibraryView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Slide across the wall to select (as in Photos): a pan that starts sideways selects at once; one that starts up
/// or down is the scroll view's. While selecting, a finger near the top or bottom edge scrolls the wall on.
/// UIKit, not a SwiftUI drag: a drag gesture inside the scroll view took every touch on iOS 27.
struct SlideSelectRecognizer: UIGestureRecognizerRepresentable {
    var enabled: Bool
    var moved: (CGPoint) -> Void
    var ended: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let r = UIPanGestureRecognizer()
        r.delegate = context.coordinator
        r.maximumNumberOfTouches = 1
        return r
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = enabled
        context.coordinator.moved = moved
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let c = context.coordinator
        switch recognizer.state {
        case .began, .changed:
            let wall = context.converter.location(in: .named("wall"))
            let local = recognizer.location(in: recognizer.view)
            c.offset = CGPoint(x: wall.x - local.x, y: wall.y - local.y)   // the wall in the recognizer's view
            c.track(recognizer)
            moved(wall)
        default:
            c.stop()
            ended()
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var moved: (CGPoint) -> Void = { _ in }
        var offset = CGPoint.zero
        private weak var recognizer: UIPanGestureRecognizer?
        private var link: CADisplayLink?

        /// Sideways first, or it is a scroll.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        /// The scroll view's pan waits until a sideways start has been ruled out.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }

        func track(_ r: UIPanGestureRecognizer) {
            recognizer = r
            guard link == nil else { return }
            let l = CADisplayLink(target: self, selector: #selector(tick))
            l.add(to: .main, forMode: .common)
            link = l
        }

        func stop() { link?.invalidate(); link = nil }

        /// Near an edge of the visible wall: scroll that way, faster the closer the finger, and select on.
        @objc private func tick() {
            guard let r = recognizer, let view = r.view, let scroll = Self.scrollView(above: view) else { return }
            let y = r.location(in: scroll).y - scroll.contentOffset.y        // in the visible frame
            let band: CGFloat = 80
            let top = scroll.adjustedContentInset.top, bottom = scroll.bounds.height - scroll.adjustedContentInset.bottom
            var step: CGFloat = 0
            if y < top + band { step = -(top + band - y) / band * 14 }
            else if y > bottom - band { step = (y - (bottom - band)) / band * 14 }
            guard step != 0 else { return }
            let minY = -scroll.adjustedContentInset.top
            let maxY = max(minY, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
            let next = min(max(scroll.contentOffset.y + step, minY), maxY)
            guard next != scroll.contentOffset.y else { return }
            scroll.contentOffset.y = next
            let local = r.location(in: view)
            moved(CGPoint(x: local.x + offset.x, y: local.y + offset.y))
        }

        private static func scrollView(above view: UIView) -> UIScrollView? {
            var v: UIView? = view
            while let s = v { if let scroll = s as? UIScrollView { return scroll }; v = s.superview }
            return nil
        }
    }
}

/// One action of a selection bar: icon over word, every tile the same width (as Photos' toolbar); dimmed when off.
struct BarTile: View {
    let title: String
    let symbol: String
    var destructive = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
            Text(title).font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(destructive ? Color(red: 1, green: 0.55, blue: 0.5) : Color.labCream)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(destructive && enabled ? Color.red.opacity(0.22) : Color.white.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(enabled ? 1 : 0.5)
        .contentShape(Rectangle())
    }
}
