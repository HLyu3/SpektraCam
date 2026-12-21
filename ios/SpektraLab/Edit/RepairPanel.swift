//  RepairPanel.swift — 取景 › 修复: tap specks of dust on the picture to heal them (`Edit/Repair.swift`).

import SwiftUI

struct RepairPanel: View {
    let model: ViewModel
    @State private var size = 0.015

    var body: some View {
        ToolScroll {
            Button {
                model.repairNote = model.repairRefusal
                if model.repairRefusal == nil { model.pickingRepair.toggle() }
            } label: {
                Label(model.pickingRepair ? String(localized: "点照片上的灰尘或污点…（再点这里结束）") : String(localized: "开始修复：点照片上的污点"),
                      systemImage: "bandage")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(model.pickingRepair ? Color.labRed.opacity(0.35) : Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.labCream)
            FinishSlider(title: String(localized: "修复点大小"), value: $size, range: 0.004...0.06, rest: 0.015,
                         text: { String(format: "%.1f%%", $0 * 100) })
                .onChange(of: size) { _, v in model.repairSize = v }
            if let spots = model.recipe.repairs, !spots.isEmpty {
                HStack {
                    Button(String(localized: "撤掉最后一个")) { model.edit { $0.repairs = Array(spots.dropLast()) } }
                    Spacer()
                    Text(String(localized: "共 \(spots.count) 处")).foregroundStyle(Color.labCream.opacity(0.6))
                    Spacer()
                    Button(String(localized: "全部清除"), role: .destructive) { model.edit { $0.repairs = nil } }
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(Color.labCream)
            }
            Note(model.repairNote ?? String(localized: "在胶片曝光之前把污点、灰尘补掉：从旁边相似的地方取一块，按边缘的明暗融进去，再让胶片的颗粒盖在上面，看不出补过。修复点记在原图上，以后改裁剪也还在原处。复制配方时不会带上。"))
        }
        .onAppear { size = model.repairSize }
        .onDisappear { model.pickingRepair = false }
    }
}
