//  OlderSystems.swift — iOS 17's ways to what SwiftUI does by itself from iOS 18 on: UIKit's recognizers on a SwiftUI view, the
//  volume buttons as the shutter, a page-sized sheet. All of it goes when the app's minimum is iOS 18 again. And an A10's GPU.

import AVKit
import Metal
import SwiftUI

enum Older {
    /// DEBUG, _OLD=1: iOS 17's ways on a newer system.
    static let forced: Bool = {
#if DEBUG
        ProcessInfo.processInfo.environment["SPEKTRAFILM_UI_TEST_OLD"] == "1"
#else
        false
#endif
    }()

    /// 胶片相机, its shelf and the darkroom: RealityKit lights a scene from a picture, and sorts clear things, only from iOS 18 on.
    static let hasFilmCamera: Bool = { if #available(iOS 18.0, *), !forced { true } else { false } }()

    /// An A10's GPU (iPad 6 and 7, iPad Pro of 2017): thread groups of one size and 16 KB. The simulator has its own ways.
    static let smallGPU: Bool = {
#if targetEnvironment(simulator)
        forced
#else
        forced || MTLCreateSystemDefaultDevice()?.supportsFamily(.apple4) == false
#endif
    }()

    /// Where controls float over a picture with recognizers, in the window (`floatsOverPicture`).
    @MainActor fileprivate static var floating: [UUID: CGRect] = [:]
}

// MARK: - UIKit's recognizers

/// One of UIKit's recognizers on a SwiftUI view (`View.touch`).
@MainActor
protocol PageTouch {
    associatedtype Recognizer: UIGestureRecognizer
    associatedtype Keeper: TouchKeeper
    func keeper() -> Keeper
    func recognizer() -> Recognizer
    func update(_ recognizer: Recognizer, _ keeper: Keeper)
    /// `at`: on the view.
    func happened(_ recognizer: Recognizer, at: CGPoint, _ keeper: Keeper)
}

/// The recognizer's delegate.
class TouchKeeper: NSObject, UIGestureRecognizerDelegate {
    /// From the window's points to the view's.
    var local: (CGPoint) -> CGPoint = { $0 }
    /// iOS 17: whether a touch there is the view's at all.
    fileprivate var mine: (CGPoint) -> Bool = { _ in true }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { mine(touch.location(in: nil)) }
}

extension View {
    @ViewBuilder func touch<T: PageTouch>(_ touch: T) -> some View {
        if #available(iOS 18.0, *), !Older.forced { gesture(TouchGesture(touch: touch)) } else { background(TouchRelay(touch: touch)) }
    }

    /// A control over a picture that has recognizers: on iOS 17 they are kept off its place, which SwiftUI sees to itself later on.
    @ViewBuilder func floatsOverPicture() -> some View {
        if #available(iOS 18.0, *), !Older.forced { self } else { modifier(Floating()) }
    }
}

@available(iOS 18.0, *)
private struct TouchGesture<T: PageTouch>: UIGestureRecognizerRepresentable {
    let touch: T

    func makeCoordinator(converter: CoordinateSpaceConverter) -> T.Keeper {
        let keeper = touch.keeper()
        keeper.local = { converter.convert(globalPoint: $0) }
        return keeper
    }
    func makeUIGestureRecognizer(context: Context) -> T.Recognizer {
        let recognizer = touch.recognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }
    func updateUIGestureRecognizer(_ recognizer: T.Recognizer, context: Context) { touch.update(recognizer, context.coordinator) }
    func handleUIGestureRecognizerAction(_ recognizer: T.Recognizer, context: Context) {
        touch.happened(recognizer, at: context.converter.localLocation, context.coordinator)
    }
}

/// The same by hand: an empty view behind the SwiftUI one says where that is, and the recognizer sits on the page both are on, beside all the
/// others there, so what they agree among themselves holds.
private struct TouchRelay<T: PageTouch>: UIViewRepresentable {
    let touch: T

    @MainActor final class Link {
        var touch: T
        let keeper: T.Keeper, recognizer: T.Recognizer
        init(_ touch: T) { self.touch = touch; keeper = touch.keeper(); recognizer = touch.recognizer() }
    }

    func makeCoordinator() -> Link { Link(touch) }
    func makeUIView(context: Context) -> TouchPad {
        let link = context.coordinator, pad = TouchPad(link.recognizer)
        link.keeper.local = { [weak pad] in pad?.convert($0, from: nil) ?? $0 }
        link.keeper.mine = { [weak pad] p in
            guard let pad else { return false }
            return pad.bounds.contains(pad.convert(p, from: nil)) && !Older.floating.values.contains { $0.contains(p) }
        }
        link.recognizer.delegate = link.keeper
        pad.happened = { [unowned link] in link.touch.happened(link.recognizer, at: link.keeper.local(link.recognizer.location(in: nil)), link.keeper) }
        return pad
    }
    func updateUIView(_ pad: TouchPad, context: Context) {
        context.coordinator.touch = touch
        touch.update(context.coordinator.recognizer, context.coordinator.keeper)
    }
}

private final class TouchPad: UIView {
    private let recognizer: UIGestureRecognizer
    var happened: () -> Void = {}

    init(_ recognizer: UIGestureRecognizer) {
        self.recognizer = recognizer
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        recognizer.addTarget(self, action: #selector(fired))
    }
    required init?(coder: NSCoder) { nil }

    @objc private func fired() { happened() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        recognizer.view?.removeGestureRecognizer(recognizer)
        guard window != nil else { return }
        var up: UIResponder? = self
        while let at = up, !(at is UIViewController) { up = at.next }
        (up as? UIViewController)?.view.addGestureRecognizer(recognizer)
    }
}

private struct Floating: ViewModifier {
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Older.floating[id] = $0 }
            .onDisappear { Older.floating[id] = nil }
    }
}

// MARK: - the rest

extension MTLComputeCommandEncoder {
    /// The pipeline (set already) over so many threads; where groups are all of one size, in one the threads divide into.
    func cover(_ width: Int, _ height: Int, by pipeline: MTLComputePipelineState) {
        var w = pipeline.threadExecutionWidth, h = max(1, pipeline.maxTotalThreadsPerThreadgroup / w)
        if !Older.smallGPU {
            dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
        } else {
            while width % w > 0 { w -= 1 }
            while height % h > 0 { h -= 1 }
            dispatchThreadgroups(MTLSize(width: width / w, height: height / h, depth: 1), threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
        }
    }
}

extension View {
    /// Camera Control and the volume buttons, pressed and let go.
    @ViewBuilder func shutterButtons(on: Bool, _ pressed: @escaping () -> Void) -> some View {
        if #available(iOS 18.0, *), !Older.forced {
            onCameraCaptureEvent(isEnabled: on) { if $0.phase == .ended { pressed() } }
        } else if #available(iOS 17.2, *) {
            background(ShutterButtons(on: on, pressed: pressed))
        } else {
            self
        }
    }

    @ViewBuilder func pageSized() -> some View {
        if #available(iOS 18.0, *), !Older.forced { presentationSizing(.page) } else { self }
    }
}

@available(iOS 17.2, *)
private struct ShutterButtons: UIViewRepresentable {
    let on: Bool
    let pressed: () -> Void

    @MainActor final class Link { var pressed: () -> Void = {}; var interaction: AVCaptureEventInteraction? }
    func makeCoordinator() -> Link { Link() }
    func makeUIView(context: Context) -> UIView {
        let view = UIView(), link = context.coordinator
        view.isUserInteractionEnabled = false
        let interaction = AVCaptureEventInteraction { [weak link] event in if event.phase == .ended { link?.pressed() } }
        view.addInteraction(interaction)
        link.interaction = interaction
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.pressed = pressed
        context.coordinator.interaction?.isEnabled = on
    }
}
