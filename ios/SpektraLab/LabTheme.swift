//  LabTheme.swift — the darkroom palette (`Color.lab*`), Liquid Glass helpers with their material fallback, and
//  the graphite backdrop with its grain. Split out of ContentView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

extension Color {
    /// Warm graphite, the darkroom's walls (the app's own look since 2026-11-16, not the community app's).
    static var labInk: Color { Color(red: 0.062, green: 0.059, blue: 0.055) }
    static var labPanel: Color { Color(red: 0.112, green: 0.106, blue: 0.098) }
    /// Paper white.
    static var labCream: Color { Color(red: 0.965, green: 0.945, blue: 0.905) }
    /// The accent: a safelight through an amber filter. Named `labRed` from the old palette (every screen uses it).
    static var labRed: Color { Color(red: 0.937, green: 0.604, blue: 0.188) }
}

extension View {
    /// Liquid Glass on iOS 26 and later; the same layout in a material on iOS 18 (Apple went from 18 to 26; 18 is the minimum).
    @ViewBuilder
    nonisolated func labGlass<S: Shape>(_ active: Bool = true, in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(active ? .regular : .clear, in: shape)
        } else if active {
            background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.10), lineWidth: 1))
        } else {
            self
        }
    }

    @ViewBuilder
    nonisolated func labGlassInteractive<S: Shape>(_ active: Bool = true, in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(active ? .regular.interactive() : .clear, in: shape)
        } else if active {
            background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.10), lineWidth: 1))
        } else {
            self
        }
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

/// The darkroom: warm graphite, a faint amber safelight from the top, and film grain over all of it. The grain
/// is a small noise tile made once in code (no image asset) and tiled.
struct LabBackdrop: View {
    var body: some View {
        ZStack {
            Color.labInk
            RadialGradient(colors: [Color.labRed.opacity(0.10), .clear],
                           center: UnitPoint(x: 0.5, y: -0.08), startRadius: 10, endRadius: 520)
            LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
            Image(uiImage: Self.grain)
                .resizable(resizingMode: .tile)
                .opacity(0.055)
                .blendMode(.screen)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }

    /// 192 px of luminance noise, a little clumped like grain (each speck drawn at a random size).
    static let grain: UIImage = {
        let side = 192
        let r = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; return f
        }())
        return r.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            var rng = SystemRandomNumberGenerator()
            for _ in 0..<(side * side / 3) {
                let v = CGFloat.random(in: 0.2...1, using: &rng)
                UIColor(white: v, alpha: CGFloat.random(in: 0.25...0.9, using: &rng)).setFill()
                let d = CGFloat.random(in: 0.6...1.8, using: &rng)
                ctx.fill(CGRect(x: CGFloat.random(in: 0..<CGFloat(side), using: &rng),
                                y: CGFloat.random(in: 0..<CGFloat(side), using: &rng), width: d, height: d))
            }
        }
    }()
}
