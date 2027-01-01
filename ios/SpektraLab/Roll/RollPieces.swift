//  RollPieces.swift — what the film camera's page and the darkroom's share: the page on its side, their buttons, the line of
//  sight from the page into the scene, the phone's own movement, haptics.

import CoreMotion
import simd
import SwiftUI

/// A page that always lies on its side, as one holds a camera: turned in an upright window, which stays as it is.
struct SidewaysPage<Content: View>: View {
    @ViewBuilder let content: (_ size: CGSize, _ edges: EdgeInsets, _ turned: Bool) -> Content

    var body: some View {
        GeometryReader { geo in
            let i = geo.safeAreaInsets
            let whole = CGSize(width: geo.size.width + i.leading + i.trailing, height: geo.size.height + i.top + i.bottom)
            let upright = whole.height > whole.width
            let size = upright ? CGSize(width: whole.height, height: whole.width) : whole
            // Turned a quarter: the window's top is the page's left.
            let edges = upright ? EdgeInsets(top: i.trailing, leading: i.top, bottom: i.leading, trailing: i.bottom) : i
            content(size, edges, upright)
                .frame(width: size.width, height: size.height)
                .rotationEffect(.degrees(upright ? 90 : 0))
                .position(x: geo.size.width / 2 + (i.trailing - i.leading) / 2, y: geo.size.height / 2 + (i.bottom - i.top) / 2)
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        // The page's right side is the phone's bottom edge: a hand there must not go home by mistake. (A hidden home
        // indicator would switch this protection off.)
        .defersSystemGestures(on: .all)
    }
}

/// A button with words, in one of the page's corners.
struct RollCorner: View {
    let title: String, symbol: String
    var strong = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(.footnote, weight: .semibold)).foregroundStyle(strong ? Color.black : Color.labCream)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .modifier(Glass(strong: strong))
        }
        .buttonStyle(.plain)
    }

    private struct Glass: ViewModifier {
        let strong: Bool
        func body(content: Content) -> some View {
            if strong { content.background(Color.labRed, in: Capsule()) } else { content.labGlassInteractive(in: Capsule()) }
        }
    }
}

struct RollIcon: View {
    let symbol: String, label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(.callout, weight: .semibold))
                .foregroundStyle(Color.labCream)
                .frame(width: 44, height: 44)
                .labGlassInteractive(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The page's foot: buttons at both ends and the line of help between them, on two lines where there is little room.
struct RollFoot<Left: View, Right: View>: View {
    let hint: RollHint?
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            HStack(alignment: .bottom, spacing: 8) { left }.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
            ZStack { hint?.transition(.opacity) }.layoutPriority(1)                          // in the page's middle while there is room
            HStack(alignment: .bottom, spacing: 8) { right }.fixedSize().frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// The help at the page's foot, and the button that does the step for you.
struct RollHint: View {
    let text: String
    /// None while there is nothing to do but wait.
    var show: (() -> Void)?

    var body: some View {
        ZStack { row.id(text).transition(.opacity) }
            .animation(.easeInOut(duration: 0.25), value: text)
    }

    private var row: some View {
        HStack(spacing: 12) {
            Text(text).font(.system(.footnote, weight: .medium)).foregroundStyle(Color.labCream)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 5).frame(minHeight: 40)
            if let show {
                Button(action: show) {
                    Text(String(localized: "示范")).font(.system(.footnote, weight: .semibold)).foregroundStyle(Color.labRed)
                        .frame(minHeight: 40).padding(.horizontal, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: "替你做这一步"))
            }
        }
        .padding(.leading, 18).padding(.trailing, show == nil ? 18 : 12)
        .labGlassNote(in: RoundedRectangle(cornerRadius: 22))
    }
}

/// The line of sight from the page into the scene, in millimetres.
struct RollSight {
    let from: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, ahead: SIMD3<Float>, scale: Float, size: CGSize

    /// `view`: how much is seen upright, in degrees.
    init(from: SIMD3<Float>, at: SIMD3<Float>, view: Float, size: CGSize) {
        self.from = from; self.size = size
        ahead = simd_normalize(at - from); right = simd_normalize(simd_cross(ahead, SIMD3(0, 1, 0))); up = simd_cross(right, ahead)
        scale = Float(size.height) / 2 / tan(view / 2 * .pi / 180)
    }

    /// A point of the scene on the page, and how many points a millimetre is there.
    func onScreen(_ p: SIMD3<Float>) -> (CGPoint, CGFloat) {
        let d = p - from, z = max(simd_dot(d, ahead), 1), k = scale / z
        return (CGPoint(x: size.width / 2 + CGFloat(simd_dot(d, right) * k), y: size.height / 2 - CGFloat(simd_dot(d, up) * k)), CGFloat(k))
    }

    /// Where the line of sight through `at` meets the plane through `p` with normal `n`.
    func under(_ at: CGPoint, _ p: SIMD3<Float>, _ n: SIMD3<Float>) -> SIMD3<Float>? {
        let d = ahead * scale + right * Float(at.x - size.width / 2) - up * Float(at.y - size.height / 2)
        let k = simd_dot(p - from, n) / simd_dot(d, n)
        return k > 0 && k.isFinite ? from + d * k : nil
    }
}

/// The phone turned a little, one sees a little round what stands there, and the light slides over the metal. In degrees.
struct RollSway {
    private var level: SIMD2<Float>?
    private(set) var by = SIMD2<Float>.zero

    mutating func follow(_ g: CMAcceleration, _ dt: Float) {
        // Held on its side: x of the page runs along the phone's y.
        let now = SIMD2(Float(g.y), Float(g.z))
        let rest = level.map { $0 + (now - $0) * min(dt * 0.35, 1) } ?? now          // what is level creeps after the hand
        level = rest
        let want = simd_clamp((now - rest) * SIMD2(26, 26), SIMD2(repeating: -9), SIMD2(repeating: 9))
        by += (want - by) * min(dt * 9, 1)
    }

    mutating func rest() { level = nil }
}

@MainActor
enum RollTap {
    private static var generators: [Int: UIImpactFeedbackGenerator] = [:]

    static func play(_ style: UIImpactFeedbackGenerator.FeedbackStyle, _ strength: CGFloat = 1) {
        guard UserDefaults.standard.object(forKey: "SpektraLab.haptics") as? Bool ?? true else { return }
        generators[style.rawValue, default: UIImpactFeedbackGenerator(style: style)].impactOccurred(intensity: strength)
    }
}

/// A page a finger can be shown on (`RollGuide`).
@MainActor
protocol RollGuided: AnyObject {
    /// The way of the finger for the step at hand, on the page; one point = a press. `goal`: something is carried to its end.
    var guide: (way: [CGPoint], goal: Bool)? { get }
    /// When the hand last did something, how long it must rest before the guide comes, and whether it or the page is at work.
    var quiet: Double { get }
    var patience: Double { get }
    var busy: Bool { get }
}
