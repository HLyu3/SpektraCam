//  LabTheme.swift — the darkroom palette (`Color.lab*`), Liquid Glass helpers with their material fallback, and
//  the graphite backdrop with its grain. Split out of ContentView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

extension Color {
    /// The pages' ground: pure black since 2026-12-07 (the owner: one with the camera and the status bar).
    static var labInk: Color { .black }
    static var labPanel: Color { .black }   // black since 2026-12-07 (the owner), was graphite
    /// Paper white.
    static var labCream: Color { Color(red: 0.965, green: 0.945, blue: 0.905) }
    /// The accent: a safelight through an amber filter. Named `labRed` from the old palette (every screen uses it).
    static var labRed: Color { Color(red: 0.937, green: 0.604, blue: 0.188) }
}

extension View {
    /// Liquid Glass on iOS 26 and later; the same layout in a material on iOS 18 (Apple went from 18 to 26; 18 is the minimum).
    /// Under `labBare` (controls drawn straight on the camera's picture) no surface at all.
    nonisolated func labGlass<S: Shape>(_ active: Bool = true, in shape: S) -> some View {
        modifier(LabGlassSurface(active: active, interactive: false, shape: shape))
    }

    nonisolated func labGlassInteractive<S: Shape>(_ active: Bool = true, in shape: S) -> some View {
        modifier(LabGlassSurface(active: active, interactive: true, shape: shape))
    }

    /// A tinted glass surface. Used for the one primary action on a screen
    /// (add photos, paste a recipe), so the rest of the chrome stays neutral.
    @ViewBuilder
    nonisolated func labGlassTint<S: Shape>(_ tint: Color, in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            background(tint.opacity(0.42), in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
    }
}

extension View {
    /// Sheets and popovers: the system's Liquid Glass on iOS 26 and later (the darkroom ink shows through it);
    /// the opaque ink before it.
    @ViewBuilder
    func labSheetBackground() -> some View {
        if #available(iOS 26.0, *) { self } else { presentationBackground(Color.labInk) }
    }
}

extension EnvironmentValues {
    /// Controls drawn straight on the camera's picture, as Camera's zoom numbers: no glass, no fill (the iPad on its side).
    @Entry var labBare = false
}

struct LabGlassSurface<S: Shape>: ViewModifier {
    let active: Bool
    let interactive: Bool
    let shape: S
    @Environment(\.labBare) private var bare

    nonisolated init(active: Bool, interactive: Bool, shape: S) {
        self.active = active; self.interactive = interactive; self.shape = shape
    }

    @ViewBuilder func body(content: Content) -> some View {
        if bare {
            content
        } else if #available(iOS 26.0, *) {
            content.glassEffect(active ? (interactive ? .regular.interactive() : .regular) : .clear, in: shape)
        } else if active {
            content.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.10), lineWidth: 1))
        } else {
            content
        }
    }
}

/// Glass buttons that blend into each other on iOS 26; a plain group before it.
struct LabGlassGroup<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: Content
    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Every page's ground: plain black (2026-12-07; was graphite + an amber glow + grain).
struct LabBackdrop: View {
    var body: some View { Color.black.ignoresSafeArea() }
}

// MARK: - one layout for every screen

/// Pages follow the room their window gives them, never the device: an iPhone, an iPhone Duo's outer or inner screen
/// and an iPad share one set of pages, laid out wider where there is room (2026-12-06).
enum LabLayout {
    /// From here on a page puts its tools beside the picture instead of under it.
    static let wideWidth: CGFloat = 600
    /// The width of the phone-shaped column the camera and the tool decks keep on a wide window.
    static let columnWidth: CGFloat = 420

    /// A phone-width window with a wide right inset (the folded iPhone Duo's status bar strip): the camera's
    /// settings column stands in that strip (`CameraView.sideStrip`).
    static func cameraInStrip(width: CGFloat, trailing: CGFloat) -> Bool { !isWide(width) && trailing >= 50 }

    static func isWide(_ width: CGFloat) -> Bool { width >= wideWidth }
    /// Tools beside the picture: a wide window that is also on its side. A tall wide one (an iPad upright) keeps
    /// them under the picture, which leaves the picture more room there.
    static func toolsBeside(_ size: CGSize) -> Bool { isWide(size.width) && size.width >= size.height }
    /// The wall's tiles a row: the chosen count on a phone, scaled by how many 440 pt phone widths fit on a wide
    /// window (so a tile stays about the size it is on a phone), at most 14.
    static func tilesPerRow(_ chosen: Int, width: CGFloat) -> Int {
        let n = min(max(chosen, 1), 14)
        guard isWide(width) else { return n }
        return min(14, max(n, Int((CGFloat(n) * width / 440).rounded())))
    }
}

extension EnvironmentValues {
    /// The window's width in points, measured once at the root (`LabWindowWidth`).
    @Entry var labWindowWidth: CGFloat = 400
    /// The window's size in points (`LabWindowWidth`).
    @Entry var labWindowSize = CGSize(width: 400, height: 800)
    /// The window's right safe inset (`LabWindowWidth`): the folded iPhone Duo's status bar strip. Measured at the
    /// root so a page that lays itself out into the strip does not change the number it reads.
    @Entry var labTrailingInset: CGFloat = 0
    /// The editor's deck is a full-height column (`EditorDeck(sidebar:)`): panels may lay out vertically.
    @Entry var labDeckSidebar = false
}

/// Measures the window and hands its size down (`EnvironmentValues.labWindowWidth`, `labWindowSize`).
struct LabWindowWidth: ViewModifier {
    @State private var size = CGSize(width: 400, height: 800)
    @State private var trailing: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailing = $0 }
            .environment(\.labWindowWidth, size.width)
            .environment(\.labWindowSize, size)
            .environment(\.labTrailingInset, trailing)
    }
}

/// A secondary menu: on a wide window a popover beside the button that opened it (a sheet rose from the bottom edge
/// of a whole iPad, far from the control); on a phone the sheet it always was.
struct AnchoredPanel<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    var anchored: Bool
    var arrowEdge: Edge = .top
    @ViewBuilder var panel: () -> Panel

    func body(content: Content) -> some View {
        content
            .popover(isPresented: anchored ? $isPresented : .constant(false), arrowEdge: arrowEdge) {
                panel()
                    .frame(minWidth: 340, idealWidth: 400, maxWidth: 440, minHeight: 360, idealHeight: 560)
                    .labSheetBackground()
                    .presentationCompactAdaptation(.popover)
            }
            .sheet(isPresented: anchored ? .constant(false) : $isPresented) {
                panel()
                    .presentationDetents([.medium, .large])
                    .labSheetBackground()
            }
    }
}

extension View {
    func anchoredPanel<P: View>(isPresented: Binding<Bool>, anchored: Bool, arrowEdge: Edge = .top,
                                @ViewBuilder panel: @escaping () -> P) -> some View {
        modifier(AnchoredPanel(isPresented: isPresented, anchored: anchored, arrowEdge: arrowEdge, panel: panel))
    }
}
