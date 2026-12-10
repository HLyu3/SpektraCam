//  PasteGroupsSheet.swift — 选择性复制's choice: which parts of the copied look a paste writes (`RecipeGroup`), opened
//  from the wall's clipboard banner. Remembered for every later paste.

import SwiftUI

struct PasteGroupsSheet: View {
    var model: ViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(RecipeGroup.allCases) { g in
                        Toggle(g.title, isOn: Binding(
                            get: { model.clipboardGroups.contains(g) },
                            set: { on in
                                var s = model.clipboardGroups
                                if on { s.insert(g) } else { s.remove(g) }
                                if !s.isEmpty { model.clipboardGroups = s }
                            }))
                    }
                } footer: {
                    Text(String(localized: "粘贴时只写入勾选的部分，其余保持目标照片自己的。片边与日期、水印通常属于单张照片，默认不粘贴。裁剪从不粘贴。"))
                }
                Section {
                    Button(String(localized: "恢复默认")) { model.clipboardGroups = RecipeGroup.defaultSelection }
                    Button(String(localized: "全部")) { model.clipboardGroups = Set(RecipeGroup.allCases) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.labInk.ignoresSafeArea())
            .navigationTitle(String(localized: "粘贴哪些内容"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "完成")) { dismiss() } } }
        }
        .tint(Color.labRed)
        .presentationDetents([.medium, .large])
        .labSheetBackground()
    }
}
