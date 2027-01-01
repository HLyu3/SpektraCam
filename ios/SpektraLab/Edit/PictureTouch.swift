//  PictureTouch.swift — the fingers on the editor's picture, all UIKit's recognizers: they know one another, follow two fingers,
//  and do not take a short drag for a tap, as SwiftUI's do.

import SwiftUI
import UIKit

/// One finger or two on the picture move it, a tap clears the page round it, a hold shows the imported photograph.
struct PictureGestures: ViewModifier {
    let moves, taps, holds: Bool
    let drag: (UIPanGestureRecognizer) -> Void
    let pinch: (UIPinchGestureRecognizer, CGPoint) -> Void
    let tap, twoTaps: () -> Void
    let hold: (Bool) -> Void

    func body(content: Content) -> some View {
        content
            .touch(PictureTouch(on: moves, UIPanGestureRecognizer()) { pan, _ in drag(pan) })
            .touch(PictureTouch(on: moves, UIPinchGestureRecognizer()) { pinch($0, $1) })
            .touch(PictureTouch(on: taps, UITapGestureRecognizer()) { _, _ in tap() })
            .touch(PictureTouch(on: taps, { let two = UITapGestureRecognizer(); two.numberOfTapsRequired = 2; return two }()) { _, _ in twoTaps() })
            .touch(PictureTouch(on: holds, { let hold = UILongPressGestureRecognizer(); hold.minimumPressDuration = 0.25; return hold }()) { press, _ in
                if press.state != .changed { hold(press.state == .began) }
            })
    }
}

extension View {
    /// A picture placed under a window in a sheet: one finger or two move it, two spread it. `by`: what they have done since
    /// the last call, so the finger left over from a pinch goes on from where the picture is.
    func placed(_ by: @escaping (_ move: CGSize, _ spread: CGFloat) -> Void) -> some View {
        touch(PictureTouch(alone: true, UIPanGestureRecognizer()) { pan, _ in
            let way = pan.translation(in: pan.view)
            pan.setTranslation(.zero, in: pan.view)
            by(CGSize(width: way.x, height: way.y), 1)
        })
        .touch(PictureTouch(alone: true, UIPinchGestureRecognizer()) { pinch, _ in
            by(.zero, pinch.scale)
            pinch.scale = 1
        })
    }
}

/// One of UIKit's recognizers on the picture: SwiftUI's drag does not follow two fingers, and its tap counts a drag of up to
/// some 20 points as one.
struct PictureTouch<Recognizer: UIGestureRecognizer>: PageTouch {
    let on, alone: Bool
    let make: () -> Recognizer
    let act: (Recognizer, CGPoint) -> Void

    init(on: Bool = true, alone: Bool = false, _ make: @autoclosure @escaping () -> Recognizer, _ act: @escaping (Recognizer, CGPoint) -> Void) {
        self.on = on; self.alone = alone; self.make = make; self.act = act
    }

    func keeper() -> PictureTouches { PictureTouches(alone: alone) }
    func recognizer() -> Recognizer { make() }
    func update(_ recognizer: Recognizer, _ keeper: PictureTouches) { recognizer.isEnabled = on }
    func happened(_ recognizer: Recognizer, at: CGPoint, _ keeper: PictureTouches) { act(recognizer, at) }
}

/// How the picture's recognizers stand to one another.
final class PictureTouches: TouchKeeper {
    /// Not beside anyone else's: a sheet's own pull goes on with the finger that moves a picture in it.
    private let alone: Bool
    init(alone: Bool) { self.alone = alone }

    /// Fingers move and spread the picture at once; a tap or a hold is one of them alone.
    func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
        func moves(_ g: UIGestureRecognizer) -> Bool { g is UIPanGestureRecognizer || g is UIPinchGestureRecognizer }
        if alone { return moves(b) && b.delegate is PictureTouches }
        return moves(a) && moves(b) || !(b.delegate is PictureTouches || b is FingerDrag.Recognizer)
    }

    /// One finger on a tool's handle is not the picture's; one tap waits for a second.
    func gestureRecognizer(_ a: UIGestureRecognizer, shouldRequireFailureOf b: UIGestureRecognizer) -> Bool {
        if b is FingerDrag.Recognizer { return a is UIPanGestureRecognizer }
        guard let a = a as? UITapGestureRecognizer, let b = b as? UITapGestureRecognizer, b.delegate is PictureTouches else { return false }
        return a.numberOfTapsRequired < b.numberOfTapsRequired
    }
}

/// One finger's drag that is a tool's (修复's marks, 局部's handles and brush): it takes only a finger that came down where the
/// tool has something for it, and the picture's own drag waits to hear so (`PictureTouches`).
struct FingerDrag: PageTouch {
    let takes: (CGPoint) -> Bool
    let began: (CGPoint) -> Void
    let moved: (CGPoint) -> Void
    /// False: another finger came down, or the system took the touch away.
    let ended: (Bool) -> Void

    final class Recognizer: UIPanGestureRecognizer {
        /// Where the finger came down, in the window: a pan begins some way from there.
        private(set) var down = CGPoint.zero
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if numberOfTouches == 0, let touch = touches.first { down = touch.location(in: nil) }
            super.touchesBegan(touches, with: event)
        }
    }

    final class Keeper: TouchKeeper {
        var takes: (CGPoint) -> Bool = { _ in false }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let g = g as? Recognizer, g.numberOfTouches == 1 else { return false }
            return takes(local(g.down))
        }
        /// Beside the picture's own drag and pinch; the end of a stroke is not a tap.
        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { !(b is UITapGestureRecognizer) }
    }

    func keeper() -> Keeper { Keeper() }
    func recognizer() -> Recognizer { Recognizer() }
    func update(_ recognizer: Recognizer, _ keeper: Keeper) { keeper.takes = takes }
    func happened(_ recognizer: Recognizer, at: CGPoint, _ keeper: Keeper) {
        switch recognizer.state {
        case .began:
            began(keeper.local(recognizer.down))
            moved(at)
        case .changed:
            if recognizer.numberOfTouches > 1 {
                recognizer.isEnabled = false        // cancels it
                recognizer.isEnabled = true
            } else {
                moved(at)
            }
        case .ended: ended(true)
        case .cancelled, .failed: ended(false)
        default: break
        }
    }
}
