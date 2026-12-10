//  EditHistorySheet.swift — 编辑历史 (the editor's ⋯): the open photo's kept steps, newest first, each with when and what
//  changed; the current one marked; a tap goes back to it (`ViewModel.goBack(to:)`, undoable).

import SwiftUI

struct EditHistorySheet: View {
    var model: ViewModel
    let photoID: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let _ = model.historyVersion
        let file = model.editHistory(for: photoID)
        let steps = file.steps, at = file.at
        NavigationStack {
            List {
                if at < steps.count - 1 {
                    Section {
                        Text(String(localized: "已回到第 \(at + 1) 步。下面变灰的 \(steps.count - 1 - at) 步还留着，点一下可以再回去；只要再做新的修改，它们就会被替换掉。"))
                            .font(.footnote).foregroundStyle(Color.labCream.opacity(0.7))
                    }
                }
                Section {
                    ForEach(Array(steps.enumerated().reversed()), id: \.element.id) { i, step in
                        row(step, index: i, previous: i > 0 ? steps[i - 1] : nil, at: at)
                    }
                }
            }
            .overlay { if steps.isEmpty { Text(String(localized: "还没有历史")).foregroundStyle(.secondary) } }
            .scrollContentBackground(.hidden)
            .background(Color.labInk.ignoresSafeArea())
            .navigationTitle(String(localized: "编辑历史"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "完成")) { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Text(String(localized: "点一步就回到那一步，后面的步骤变灰、先保留；回去后再做新修改，灰掉的步骤才会被替换。每张照片最多 \(ViewModel.historyCap) 步。"))
                    .font(.caption2).foregroundStyle(Color.labCream.opacity(0.5))
                    .padding(.horizontal, 20).padding(.vertical, 8)
            }
        }
        .tint(Color.labRed)
        .presentationDetents([.medium, .large])
        .labSheetBackground()
    }

    private func row(_ step: HistoryStep, index i: Int, previous: HistoryStep?, at: Int) -> some View {
        let here = i == at, greyed = i > at
        return Button { model.goBack(to: i) } label: {
            HStack(spacing: 10) {
                Text("\(i + 1)")
                    .font(.system(.caption, weight: .bold)).monospacedDigit()
                    .frame(minWidth: 26, minHeight: 26)
                    .background(here ? Color.labRed : Color.white.opacity(0.08), in: Circle())
                    .foregroundStyle(here ? Color.black : Color.labCream)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.historyLine(step, after: previous))
                        .font(.subheadline.weight(here ? .semibold : .regular)).foregroundStyle(Color.labCream).lineLimit(2)
                    Text(step.at.formatted(date: Calendar.current.isDateInToday(step.at) ? .omitted : .abbreviated, time: .shortened)
                         + (here ? String(localized: " · 当前") : ""))
                        .font(.caption).monospacedDigit().foregroundStyle(Color.labCream.opacity(0.55))
                }
                Spacer()
            }
            .opacity(greyed ? 0.38 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(here ? Color.labRed.opacity(0.14) : Color.white.opacity(0.04))
        .accessibilityAddTraits(here ? .isSelected : [])
        .accessibilityHint(greyed ? String(localized: "已撤销的步骤，再做新修改会被替换") : "")
    }
}
