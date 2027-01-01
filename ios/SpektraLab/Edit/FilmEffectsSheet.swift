//  FilmEffectsSheet.swift — the film edge (片边) and date-back controls, embedded in the deck. Split out of ContentView.swift (2026-12-03).

import SwiftUI

// MARK: - the physical film edge and date back

/// The panels of the 片边 and 日期 tools: they change the physical gate and what is exposed on the film beside the
/// picture, rather than the picture's colour look.
struct FilmEffectsSheet: View {
    var model: ViewModel
    enum Part { case border, date }
    var part: Part

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if part == .border { borderSection } else { dateSection }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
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

            if let own = EdgeWords.of(model.filmStock, name: model.currentFilmName, on120: model.selectedGate.on120) {
                Text(String(localized: "片边文字"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.labDim)
                LookField(placeholder: own, value: model.edgeText, limit: 24) { model.setEdgeText($0) }
                    .textInputAutocapitalization(.characters)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                Text(String(localized: "留空就印这款胶片自己的字样。建议用英文字母和数字，最多 24 个字符。"))
                    .font(.caption2)
                    .foregroundStyle(Color.labDim)
            } else {
                Text(String(localized: "这款胶片在这种片幅上印什么没有资料可以参照，所以只有片基和齿孔，不印字。"))
                    .font(.caption2)
                    .foregroundStyle(Color.labDim)
            }

            Text(String(localized: "片幅"))
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.labDim)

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
                .foregroundStyle(Color.labDim)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(FilmGateCatalog.gates.filter { $0.manualOnly && $0.id != "135_sprocket" && $0.id != FilmGateCatalog.halfPairID }) { gate in
                        gateChip(id: gate.id, title: gate.title, detail: gate.detail)
                    }
                }
            }

            Text(String(localized: "片边方向"))
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.labDim)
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
            .foregroundStyle(Color.labDim)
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
                Text(String(localized: "用这种画幅的相机没有日期后背，片子上印不了日期。换 135 或 120 的画幅，或者关掉片边印在画面里。"))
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
                        .foregroundStyle(Color.labDim)
                }

                Picker(String(localized: "日期顺序"), selection: Binding(
                    get: { model.dateBackOrder },
                    set: { order in model.edit { $0.dateOrder = order == .japan ? nil : order.rawValue } })) {
                    ForEach(DateBackOrder.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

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
                        .foregroundStyle(Color.labDim)
                }

                Picker(String(localized: "角落"), selection: Binding(
                    get: { model.dateBackCorner },
                    set: { model.setDateBackCorner($0) })) {
                    ForEach(DateBackCorner.allCases) { corner in
                        Text(corner.title).tag(corner)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 18) {
                    FinishSlider(title: String(localized: "大小"), value: Binding(
                        get: { model.recipe.dateSize ?? 1 },
                        set: { v in model.edit { $0.dateSize = abs(v - 1) < 0.005 ? nil : v } }),
                                 range: 0.4...3, rest: 1, text: { String(format: "%.1f×", $0) })
                    FinishSlider(title: String(localized: "亮度"), value: Binding(
                        get: { model.recipe.dateLight ?? 0 },
                        set: { v in model.edit { $0.dateLight = abs(v) < 0.005 ? nil : v } }),
                                 range: -2...2.5, text: { Fmt.signed($0, decimals: 1) + " EV" })
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "拍摄数据"))
                        .font(.footnote)
                    LookField(placeholder: String(localized: "没有记录，可以自己写，如 1/125  F2.8"), value: model.shootingDataText, limit: 40) { model.setShootingDataText($0) }
                        .textInputAutocapitalization(.never)
                        .font(.system(.footnote, design: .monospaced))
                        .padding(10)
                        .background(Color.white.opacity(0.055),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text(model.filmBorderEnabled
                         ? String(localized: "照片自己的快门、光圈、ISO 和焦距，可以改；清空就不印。120 印在片边留白，135 印在两格之间。")
                         : String(localized: "打开片边才会印：它在画面外面。"))
                        .font(.caption2)
                        .foregroundStyle(Color.labDim)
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
                    .font(.system(.caption2, weight: .semibold))
                    .foregroundStyle(selected ? Color.labCream : Color.labCream.opacity(0.8))
                Text(detail)
                    .font(.system(.caption2, weight: .medium))
                    .foregroundStyle(selected ? Color.labRed : Color.labDim)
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
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A line of text kept in the look as it is typed, so leaving the panel or the photo loses nothing; undo, redo and reset
/// show in it.
private struct LookField: View {
    let placeholder: String
    let value: String
    let limit: Int
    let commit: (String) -> Void
    @State private var text = ""
    private var kept: String { String(text.trimmingCharacters(in: .whitespaces).prefix(limit)) }

    var body: some View {
        TextField(placeholder, text: $text)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onAppear { text = value }
            .onChange(of: text) { commit(kept) }
            // A beat later: set at once after a Pinyin composition, the field went on showing the old text (iOS 27).
            .onChange(of: value) { if value != kept { let now = value; DispatchQueue.main.async { text = now } } }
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
