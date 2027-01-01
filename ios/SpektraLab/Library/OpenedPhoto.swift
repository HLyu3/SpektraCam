//  OpenedPhoto.swift — 查看 opened out of a photo's tile, and back into the tile of the one it has come to, as in Photos: only
//  the picture moves, from the tile's square to its whole shape, and the wall fades under it. And the editor's picture back into
//  its tile (`ClosedPhoto`).

import UIKit

@MainActor @Observable final class OpenedPhoto: NSObject, UIViewControllerTransitioningDelegate, UIViewControllerAnimatedTransitioning {
    /// The photo the page shows.
    @ObservationIgnored var id: UUID
    /// The page's picture of it.
    @ObservationIgnored weak var picture: UIImageView?
    /// How small two fingers left the picture, and where in the window: it is on its way back when the page closes.
    @ObservationIgnored var pinched: (scale: CGFloat, frame: CGRect)?
    /// How much of the wall showed behind the page as it was let go to close, 0…1.
    var closing: CGFloat?
    /// Its picture is in the air: over a black that is ours and under the page's bars, so the page leaves its own out. Not
    /// where the system brings the page itself (out of the long press's menu).
    private(set) var flying = false
    /// A photo's tile, brought into sight, `whole` if asked. None where the photo has left the wall, or the wall has gone.
    @ObservationIgnored private var tile: (_ id: UUID, _ whole: Bool) -> PhotoTile?
    @ObservationIgnored private var editor: CGRect?
    /// The photo tapped: for that one the wall need not move.
    @ObservationIgnored private let first: UUID
    /// That photo's tile, while its picture is away.
    @ObservationIgnored private weak var empty: PhotoTile?

    init(_ id: UUID, tile: @escaping (_ id: UUID, _ whole: Bool) -> PhotoTile?) {
        self.id = id
        first = id
        self.tile = tile
    }

    /// The editor has taken the wall's place, and shows the picture there in the window.
    func wallIsGone(for editor: CGRect?) {
        tile = { _, _ in nil }
        self.editor = editor
    }

    /// The wall begins to show behind the page.
    func lift() { if !flying { leave() } }
    func settle() { if !flying { land() } }

    private func leave() {
        land()
        empty = tile(id, id != first)
        empty?.isHidden = true
    }

    private func land() {
        if let empty, empty.face != nil { empty.isHidden = false }      // else it was put away meanwhile
        empty = nil
    }

    // MARK: - in and out

    func animationController(forPresented presented: UIViewController, presenting: UIViewController,
                             source: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? { self }
    func animationController(forDismissed dismissed: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? { self }

    /// As Photos: measured.
    func transitionDuration(using context: (any UIViewControllerContextTransitioning)?) -> TimeInterval { 0.3 }

    func animateTransition(using context: any UIViewControllerContextTransitioning) {
        let stage = context.containerView, opens = context.view(forKey: .to) != nil
        guard let page = context.view(forKey: opens ? .to : .from) else { return context.completeTransition(true) }
        let black = UIView(frame: stage.bounds)
        black.backgroundColor = .black
        black.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stage.addSubview(black)
        if opens { page.frame = stage.bounds }
        stage.addSubview(page)
        leave()
        flying = true
        page.setNeedsLayout()
        page.layoutIfNeeded()
        black.alpha = opens ? 0 : 1 - (closing ?? 0)
        page.alpha = opens ? 0 : 1
        let fade = { black.alpha = opens ? 1 : 0; page.alpha = opens ? 1 : 0 }
        let end = { [self] in
            flying = false
            land()
            context.completeTransition(true)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))      // the page's own black is there by then
                black.removeFromSuperview()
            }
        }

        let place = editor.map { stage.convert($0, from: nil) } ?? empty.map { $0.convert($0.bounds, to: stage) }, round = empty?.layer.cornerRadius ?? 0
        guard let place, let picture, let image = picture.image, !UIAccessibility.isReduceMotionEnabled else {
            return UIView.animate(withDuration: 0.25, animations: fade) { _ in end() }
        }
        UIView.animate(withDuration: 0.2, animations: fade)
        let flyer = UIImageView(image: image)
        flyer.contentMode = .scaleAspectFill
        flyer.clipsToBounds = true
        flyer.layer.cornerCurve = .continuous
        let large = pinched.map { stage.convert($0.frame, from: nil) } ?? picture.convert(picture.bounds, to: stage)
        let put = { (open: Bool) in
            flyer.frame = open ? large : place
            flyer.layer.cornerRadius = open ? 0 : round
        }
        put(!opens)
        stage.insertSubview(flyer, belowSubview: page)
        picture.isHidden = true
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0) { put(opens) } completion: { _ in
            guard opens else { return }
            picture.isHidden = false
            flyer.removeFromSuperview()
            end()
        }
        guard !opens else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            land()          // all but there: its signs come up through the picture, and the wall's own over it
            UIView.animate(withDuration: 0.15) { flyer.alpha = 0 } completion: { _ in end() }
        }
    }
}

/// The editor closes: its picture goes back into the photo's tile, over the editor that fades.
@MainActor final class ClosedPhoto {
    let id: UUID
    /// The tile has its new look only once that is developed.
    var changed = false
    private weak var canvas: UIView?
    private weak var window: UIWindow?
    private var picture: UIView?
    /// Where the picture is, in the window.
    private var frame = CGRect.zero

    /// `picture`: the shape of what the canvas shows whole; nil to leave without it.
    init(_ id: UUID, canvas: UIView?, picture: CGSize?) {
        self.id = id
        guard let canvas, let window = canvas.window, let picture, !UIAccessibility.isReduceMotionEnabled else { return }
        let fit = PictureFit(picture: picture, view: canvas.bounds.size).rect
        (self.canvas, self.window, frame) = (canvas, window, canvas.convert(fit, to: nil))
        self.picture = canvas.resizableSnapshotView(from: fit, afterScreenUpdates: false, withCapInsets: .zero)
    }

    func land(on tile: PhotoTile?) {
        guard let tile, let window, let picture, frame.width > 0, frame.height > 0 else { return }
        self.picture = nil
        let box = UIView(frame: frame), place = tile.convert(tile.bounds, to: nil)
        box.clipsToBounds = true
        box.layer.cornerCurve = .continuous
        box.isUserInteractionEnabled = false
        picture.frame = box.bounds
        box.addSubview(picture)
        window.addSubview(box)
        canvas?.isHidden = true
        tile.isHidden = true
        // The tile's square is cut out of the picture, never the picture squeezed into it.
        let k = max(place.width / frame.width, place.height / frame.height)
        UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0) {
            box.frame = place
            box.layer.cornerRadius = tile.layer.cornerRadius
            picture.transform = CGAffineTransform(scaleX: k, y: k)
            picture.center = CGPoint(x: place.width / 2, y: place.height / 2)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(280))      // all but there
            guard tile.face != nil else { return box.removeFromSuperview() }        // put away meanwhile
            tile.isHidden = false
            if changed {
                try? await Task.sleep(for: .milliseconds(120))
                guard tile.face != nil else { return box.removeFromSuperview() }
                box.frame = tile.bounds
                box.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                tile.cover = box
                // Its name and signs come up over it, as the other tile's do from under theirs.
                let words = tile.subviews
                tile.addSubview(box)
                for w in words { w.alpha = 0 }
                UIView.animate(withDuration: 0.15) { for w in words { w.alpha = tile.signs } }
            } else {
                UIView.animate(withDuration: 0.15) { box.alpha = 0 } completion: { _ in box.removeFromSuperview() }
            }
        }
    }
}
