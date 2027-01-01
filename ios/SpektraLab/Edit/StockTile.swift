//  StockTile.swift — `ParamSlider` and one film / paper tile of the strip. Split out of ContentView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

// MARK: - a slider

struct ParamSlider: View {
    let control: ParamControl
    let title: String
    @Binding var value: Double

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.footnote)
                Spacer()
                Text(formatted)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(value == control.defaultValue ? Color.labDim : Color.labCream)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { value = control.defaultValue }        // as every slider of 后期
            LabSlider(value: $value, range: control.range, neutral: control.key == FilmParam.densityCurveGamma.key ? control.defaultValue : nil)
                .tint(Color.labRed)
        }
        .accessibilityElement(children: .combine)
    }

    private var formatted: String {
        if control.key == FilmParam.exposureCompensation.key || control.key == FilmParam.printBrightness.key {
            return String(format: "%+.2f EV", value)
        }
        if control.key == FilmParam.highlightRoom.key || control.key == FilmParam.shadowRoom.key {
            return String(format: String(localized: "%.1f 档"), value)
        }
        if control.key == FilmParam.preflash.key {
            return String(format: "%.3f", value)
        }
        if control.key == FilmParam.glareAmount.key { return String(format: "%.1f×", value) }
        if control.key == FilmParam.grainSoftness.key { return String(format: "%.1f µm", value) }
        if control.range.lowerBound < 0 {
            return String(format: "%+.2f", value)
        }
        return String(format: "%.2f", value)
    }
}

// MARK: - one tile in the strip

/// A measured profile, shown on the user's own photo. The tint is only a
/// navigation cue: the picture itself is always rendered by the engine.
struct StockTile: View, Equatable {
    /// In the strip; a grid stretches it.
    static let width: CGFloat = 168
    let stock: Stock
    let selected: Bool
    /// A paper that is a classic pair for the photo's film (`StockCatalog.recommendedPapers`).
    var recommended = false
    let action: () -> Void

    /// Only what it shows: a tap elsewhere in the strip then redraws two tiles, not all 130.
    nonisolated static func == (a: StockTile, b: StockTile) -> Bool {
        a.stock.id == b.stock.id && a.selected == b.selected && a.recommended == b.recommended
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                StockArtwork(stock: stock)
                    .frame(width: 44, height: 50)
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(.caption2))
                                .foregroundStyle(Color.labRed)
                                .background(Color.labCream, in: Circle())
                                .offset(x: 2, y: 1)
                        }
                    }

                VStack(alignment: .leading, spacing: 3) {
                    Text(stock.name)
                        .font(.system(.caption2, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.labCream : Color.labCream.opacity(0.8))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .minimumScaleFactor(0.9)
                        .multilineTextAlignment(.leading)

                    Text(words)
                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(selected ? Color.labRed : Color.labDim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 5)
            .frame(minWidth: Self.width, idealWidth: Self.width, maxWidth: .infinity, minHeight: 58, maxHeight: 58, alignment: .leading)
            .background(selected ? Color.labRed.opacity(0.12) : Color.white.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(selected ? Color.labRed : Color.white.opacity(0.08),
                            lineWidth: selected ? 1.5 : 1)
            }
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.14), value: selected)
        .accessibilityLabel([stock.name, kindLabel, stock.character].compactMap { $0 }.joined(separator: "，"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var words: String {
        guard let character = stock.character else { return kindLabel }
        return recommended && !stock.monochrome ? String(localized: "推荐 · \(character)") : character
    }

    private var kindLabel: String { recommended && !stock.monochrome ? String(localized: "相纸 · 推荐") : stock.kind }
}
