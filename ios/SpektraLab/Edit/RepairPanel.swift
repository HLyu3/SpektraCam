//  RepairPanel.swift — 取景 › 修复: how the next repair is made, or the picked one's settings (`Edit/Repair.swift`). While it is
//  open one finger on the picture is its own (`RepairOverlay`).

import SwiftUI

struct RepairPanel: View {
    let model: ViewModel
    @AppStorage(RepairSettings.clone) private var clone = false
    @AppStorage(RepairSettings.line) private var line = false
    @AppStorage(RepairSettings.size) private var size = RepairSettings.restSize
    @AppStorage(RepairSettings.lineSize) private var lineSize = RepairSettings.restLineSize
    @AppStorage(RepairSettings.feather) private var feather = RepairDefaults.feather
    @AppStorage(RepairSettings.opacity) private var opacity = RepairDefaults.opacity

    var body: some View {
        let picked = model.pickedRepair, refusal = model.repairRefusal
        ToolScroll {
            if let refusal {
                Note(refusal)
                if model.edgeInTheWay && model.recipe.noFilm != true {
                    PanelButton(title: model.editor.edgeLeaving ? String(localized: "正在收起片边…") : String(localized: "收起片边，开始修复"), symbol: "bandage") {
                        model.setEdgeAside(true)
                    }
                    .disabled(model.editor.edgeLeaving)
                }
            } else {
                HStack(spacing: 10) {
                    Picker(String(localized: "方式"), selection: mode(picked)) {
                        Text(String(localized: "修复")).tag(false)
                        Text(String(localized: "仿制")).tag(true)
                    }
                    Picker(String(localized: "画法"), selection: $line) {
                        Text(String(localized: "圆点")).tag(false)
                        Text(String(localized: "笔画")).tag(true)
                    }
                }
                .pickerStyle(.segmented)
                sizeSlider(picked)
                if picked.map({ $0.clone == true }) ?? clone {
                    HStack(spacing: 18) {       // side by side, so the buttons under them stay in sight
                        FinishSlider(title: String(localized: "羽化"), value: value($feather, picked, \.feather, RepairDefaults.feather), range: 0...1,
                                     rest: RepairDefaults.feather, text: percent)
                        FinishSlider(title: String(localized: "不透明度"), value: value($opacity, picked, \.opacity, RepairDefaults.opacity), range: 0.05...1,
                                     rest: RepairDefaults.opacity, text: percent)
                    }
                }
                row(model.recipe.repairs ?? [], picked)
                Note(help(picked))
            }
        }
        .onChange(of: refusal == nil, initial: true) { _, can in
            model.pickingRepair = can
            model.editor.repairNote = nil       // a search of the last visit may have ended after it
        }
        // The next one is another kind than the picked one: let that go, or its controls would seem to be the next one's.
        .onChange(of: line) { _, _ in model.editor.repairPicked = nil }
        .onDisappear {
            model.setEdgeAside(false)
            model.pickingRepair = false
            model.editor.repairPicked = nil
            model.editor.repairHeld = nil
            model.editor.repairNote = nil
        }
    }

    private func mode(_ picked: RepairSpot?) -> Binding<Bool> {
        Binding(get: { picked.map { $0.clone == true } ?? clone }, set: { on in
            clone = on
            guard picked != nil else { return }
            model.changeRepair {
                $0.clone = on ? true : nil
                $0.feather = on ? feather : nil
                $0.opacity = on ? opacity : nil
            }
        })
    }

    private func sizeSlider(_ picked: RepairSpot?) -> some View {
        let band = picked.map { $0.along != nil } ?? line
        // The picked one's in shares of the shown picture, as the next one's is.
        let long = model.editor.photograph.map { p in
            model.crop.shownLongEdge(source: CGSize(width: p.width, height: p.height)) / Double(max(p.width, p.height, 1))
        } ?? 1
        return FinishSlider(title: String(localized: "大小"), value: Binding(get: { picked.map { $0.radius / long } ?? (band ? lineSize : size) }, set: { v in
            if band { lineSize = v } else { size = v }
            if picked != nil { model.changeRepair { $0.radius = v * long } }
        }), range: band ? 0.001...0.03 : 0.004...0.06, rest: band ? RepairSettings.restLineSize : RepairSettings.restSize,
           text: { String(format: "%.1f%%", $0 * 100) })
    }

    /// The next one's setting, and the picked clone's.
    private func value(_ next: Binding<Double>, _ picked: RepairSpot?, _ path: WritableKeyPath<RepairSpot, Double?>, _ rest: Double) -> Binding<Double> {
        Binding(get: { picked.map { $0[keyPath: path] ?? rest } ?? next.wrappedValue }, set: { v in
            next.wrappedValue = v
            if picked != nil { model.changeRepair { $0[keyPath: path] = v } }
        })
    }

    private func percent(_ v: Double) -> String { String(format: "%.0f%%", v * 100) }

    private func row(_ spots: [RepairSpot], _ picked: RepairSpot?) -> some View {
        HStack(spacing: 8) {
            if let picked {
                Button(String(localized: "换个来源"), systemImage: "arrow.triangle.2.circlepath") { model.putRepair(picked, again: true) }
                Button(String(localized: "删除"), systemImage: "trash", role: .destructive) { model.removePickedRepair() }
            } else {
                Menu {      // as sure as `RepairDetect` has to be, 0…100
                    grades(String(localized: "灰尘"), scratches: false)
                    grades(String(localized: "划痕"), scratches: true)
                } label: { Label(String(localized: "自动查找"), systemImage: "sparkle.magnifyingglass") }
                .disabled(model.editor.repairFinding)
            }
            Spacer()
            if !spots.isEmpty {
                Text(String(localized: "共 \(spots.count) 处")).foregroundStyle(Color.labCream.opacity(0.6))
                if picked == nil { Button(String(localized: "全部清除"), role: .destructive) { model.removeRepairs() } }
            }
        }
        .buttonStyle(.bordered).tint(Color.labRed)
        .font(.footnote)
    }

    private func grades(_ title: String, scratches: Bool) -> some View {
        Section(title) {
            Button(String(localized: "只找明显的")) { model.findRepairs(scratches: scratches, sensitivity: 25) }
            Button(String(localized: "标准")) { model.findRepairs(scratches: scratches, sensitivity: 50) }
            Button(String(localized: "仔细找")) { model.findRepairs(scratches: scratches, sensitivity: 75) }
        }
    }

    private func help(_ picked: RepairSpot?) -> String {
        if picked != nil {
            return String(localized: "黄圈是修的地方，白圈是取来的地方，都可以拖。再点一下黄圈就不选它。")
        }
        return clone
            ? String(localized: "仿制：把另一处原样盖过来，适合有边缘、有纹理的地方。盖在胶片曝光之前，颗粒由胶片重新长。双指放大和移动照片。")
            : String(localized: "修复：从旁边相似的地方取一块，按边缘的明暗融进去，再让胶片的颗粒盖在上面。记在原图上，以后改裁剪也还在原处；复制配方时不会带上。双指放大和移动照片。")
    }
}
