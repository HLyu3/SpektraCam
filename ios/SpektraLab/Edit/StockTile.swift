//  StockTile.swift — `ParamSlider` and one film / paper tile of the strip. Split out of ContentView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

// MARK: - a slider

struct ParamSlider: View {
    let control: ParamControl
    @Binding var value: Double

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(control.title).font(.footnote)
                Spacer()
                Text(formatted)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: control.range)
                .tint(Color.labRed)
        }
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
                                .offset(x: 4, y: -4)
                        }
                    }

                VStack(alignment: .leading, spacing: 3) {
                    Text(stock.name)
                        .font(.system(.caption2, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.labCream : Color.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .minimumScaleFactor(0.9)
                        .multilineTextAlignment(.leading)

                    Text(typeLabel)
                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(selected ? Color.labRed : Color.secondary.opacity(0.65))
                        .lineLimit(1)
                }
                .frame(width: 108, alignment: .leading)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 5)
            .frame(width: 168, height: 58, alignment: .leading)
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
        .accessibilityLabel("\(stock.name)，\(typeLabel)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var typeLabel: String {
        if stock.support == .paper { return stock.monochrome ? String(localized: "黑白相纸") : recommended ? String(localized: "相纸 · 推荐") : String(localized: "相纸") }
        if stock.monochrome { return String(localized: "黑白负片") }
        if stock.isCine { return String(localized: "电影负片") }
        return stock.type == .positive ? String(localized: "反转片") : String(localized: "负片")
    }
}
