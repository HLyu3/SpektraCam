//  FilmEffectsSheet.swift — the film edge (片边) and date-back controls, embedded in the deck or as a sheet. Split out of ContentView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

// MARK: - the physical film edge and date back

/// The controls behind the compact “片边 / 日期” chips. They stay out of the
/// preview strip until someone asks for them, because they change the
/// physical gate rather than the picture's colour look.
struct FilmEffectsSheet: View {
    var model: ViewModel
    /// `.border` or `.date` alone, embedded in the editor's deck; `.all` as a sheet.
    enum Part { case all, border, date }
    var part: Part = .all
    @Environment(\.dismiss) private var dismiss
    @State private var dataDraft = ""
    @State private var edgeDraft = ""

    var body: some View {
        if part == .all { sheet } else { embedded }
    }

    private var embedded: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if part == .border { borderSection } else { dateSection }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .onAppear { dataDraft = model.shootingDataText; edgeDraft = model.edgeText }
        .onDisappear {
            model.setEdgeText(edgeDraft)
            if dataDraft != model.shootingDataText { model.setShootingDataText(dataDraft) }
        }
    }

    private var sheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Text(String(localized: "让画面重新成为一段底片。片边、齿孔、格号、日期与拍摄数据都按上游引擎的曝光模型生成，并和照片一起显影。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    borderSection
                    dateSection
                }
                .padding(16)
            }
            .background(Color.labInk.ignoresSafeArea())
            .navigationTitle(String(localized: "片边与日期后背"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) {
                        model.setShootingDataText(dataDraft)
                        model.setEdgeText(edgeDraft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(Color.labRed)
        .presentationDetents([.large])
        .presentationBackground(Color.labInk)
        .onAppear { dataDraft = model.shootingDataText; edgeDraft = model.edgeText }
        .onDisappear {
            model.setEdgeText(edgeDraft)
            if dataDraft != model.shootingDataText {
                model.setShootingDataText(dataDraft)
            }
        }
    }

    private var borderSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(String(localized: "片边"), systemImage: "film")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { model.filmBorderEnabled },
                    set: { model.setFilmBorderEnabled($0) }))
                    .labelsHidden()
                    .tint(Color.labRed)
            }

            Text(String(localized: "片边文字"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TextField(model.currentFilmName.uppercased(), text: $edgeDraft)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { model.setEdgeText(edgeDraft) }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            Text(String(localized: "留空就印胶片名。建议用英文字母和数字，最多 24 个字符。"))
                .font(.caption2)
                .foregroundStyle(.secondary)

            Text(String(localized: "片幅"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    gateChip(id: FilmGateCatalog.automaticID,
                             title: String(localized: "自动"),
                             detail: model.selectedGate.title)
                    ForEach(FilmGateCatalog.gates.filter { !$0.manualOnly || $0.id == "135_sprocket"
                        || ($0.id == FilmGateCatalog.halfPairID && model.editingIsPair) }) { gate in
                        gateChip(id: gate.id, title: gate.title, detail: gate.detail)
                    }
                }
            }

            // Engine 2.4.1's motion-picture gauges: their own row.
            Text(String(localized: "电影画幅（颜色在“胶片”里选，如 Vision3）"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(FilmGateCatalog.gates.filter { $0.manualOnly && $0.id != "135_sprocket" && $0.id != FilmGateCatalog.halfPairID }) { gate in
                        gateChip(id: gate.id, title: gate.title, detail: gate.detail)
                    }
                }
            }

            Text(String(localized: "片边方向"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.top, 2)

            Picker(String(localized: "片边方向"), selection: Binding(
                get: { model.stripOrientation },
                set: { model.setStripOrientation($0) })) {
                ForEach(FilmStripOrientation.allCases) { orientation in
                    Text(orientation.title).tag(orientation)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!model.stripOrientationAvailable)

            HStack(spacing: 6) {
                Image(systemName: model.selectedGate.isSquare ? "square" : "rectangle.split.2x1")
                Text(model.selectedGate.isSquare
                     ? String(localized: "方形片幅没有横竖之分；画面会以中心裁切到 1:1。")
                     : String(localized: "当前 \(model.gateDisplayName) · \(model.stripOrientation.detail)。为避免拉伸，画面会中心裁切到对应方向的片条，预览与导出使用同一构图。"))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .effectCard()
    }

    private var dateSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(String(localized: "日期后背"), systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { model.dateBackEnabled },
                    set: { model.setDateBackEnabled($0) }))
                    .labelsHidden()
                    .tint(Color.labRed)
                    .disabled(!model.dateBackAvailable)
            }

            if !model.dateBackAvailable {
                Text(String(localized: "这个全景片幅在真实相机上没有日期后背，引擎会忽略日期曝光。"))
                    .font(.caption2)
                    .foregroundStyle(Color.labRed.opacity(0.85))
            }

            if model.dateBackEnabled && model.dateBackAvailable {
                HStack {
                    Text(String(localized: "日期"))
                        .font(.footnote)
                    Spacer()
                    DatePicker("", selection: Binding(
                        get: { model.dateStampDate },
                        set: { model.setDateStampDate($0) }), displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                }

                HStack {
                    Text(model.dateStampText)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(Color.labCream)
                    Spacer()
                    Text(String(localized: "负片曝光"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Picker(String(localized: "字面"), selection: Binding(
                    get: { model.dateBackStyle },
                    set: { model.setDateBackStyle($0) })) {
                    ForEach(DateBackStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                Picker(String(localized: "位置"), selection: Binding(
                    get: { model.dateBackPlacement },
                    set: { model.setDateBackPlacement($0) })) {
                    ForEach(DateBackPlacement.allCases) { placement in
                        Text(placement.title).tag(placement)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!model.filmBorderEnabled)

                if !model.filmBorderEnabled {
                    Text(String(localized: "打开片边后才能把日期放在帧与帧之间；当前会曝在画面内。"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Picker(String(localized: "角落"), selection: Binding(
                    get: { model.dateBackCorner },
                    set: { model.setDateBackCorner($0) })) {
                    ForEach(DateBackCorner.allCases) { corner in
                        Text(corner.title).tag(corner)
                    }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "拍摄数据"))
                        .font(.footnote)
                    TextField("1/125  F2.8  ISO 400  50mm", text: $dataDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                        .padding(10)
                        .background(Color.white.opacity(0.055),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text(String(localized: "120 会印在片边留白，135 会印在齿孔之间；日期仍按上面的字面曝光。"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .effectCard()
        .opacity(model.dateBackAvailable ? 1 : 0.82)
    }

    private func gateChip(id: String, title: String, detail: String) -> some View {
        let selected = model.overscanFormat == id
        return Button {
            model.setOverscanFormat(id)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(selected ? Color.labCream : Color.secondary)
                Text(detail)
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(selected ? Color.labRed : Color.secondary.opacity(0.55))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 40)
            .background(selected ? Color.labRed.opacity(0.14) : Color.white.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(selected ? Color.labRed.opacity(0.6) : Color.white.opacity(0.08),
                            lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    func effectCard() -> some View {
        padding(14)
            .background(Color.white.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.075), lineWidth: 1)
            }
    }
}
