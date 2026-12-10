//  TrashView.swift — 最近删除 (2026-12-06): photos deleted from 底片, kept 30 days (`ViewModel+Trash.swift`). Tap to
//  select; 恢复 / 删除 act on the selection, or on all when nothing is selected.

import SwiftUI

struct TrashView: View {
    var model: ViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID> = []
    @State private var confirmingDelete = false

    private var targets: Set<UUID> { selected.isEmpty ? Set(model.trash.map(\.id)) : selected }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(String(localized: "从底片删除的照片会在这里保留 \(ViewModel.trashKeepDays) 天，原片、配方和裁剪都在，之后自动删除。"))
                    .font(.footnote).foregroundStyle(Color.labCream.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 8)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 3)], spacing: 3) {
                    ForEach(model.trash) { item in tile(item) }
                }
                .padding(.horizontal, 3)
                .padding(.bottom, 90)
            }
            .overlay {
                if model.trash.isEmpty {
                    Text(String(localized: "最近删除是空的")).font(.headline).foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottom) { if !model.trash.isEmpty { actions } }
            .background(Color.labInk.ignoresSafeArea())
            .navigationTitle(String(localized: "最近删除"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(String(localized: "完成")) { dismiss() } }
                if !model.trash.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(selected.count == model.trash.count ? String(localized: "取消全选") : String(localized: "全选")) {
                            selected = selected.count == model.trash.count ? [] : Set(model.trash.map(\.id))
                        }
                    }
                }
            }
            .confirmationDialog(String(localized: "永久删除 \(targets.count) 张？"), isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button(String(localized: "永久删除 \(targets.count) 张"), role: .destructive) {
                    model.purgeTrash(targets)
                    selected = []
                }
            } message: {
                Text(String(localized: "原片、配方和裁剪都会删掉，不能恢复。已经在“照片”里的原片和成片不受影响。"))
            }
        }
        .tint(Color.labRed)
        .labSheetBackground()
    }

    private func tile(_ item: TrashedPhoto) -> some View {
        let on = selected.contains(item.id)
        return Button {
            if on { selected.remove(item.id) } else { selected.insert(item.id) }
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { Image(uiImage: item.photo.thumbnail).resizable().scaledToFill() }
                .clipped()
                .opacity(on ? 0.6 : 1)
                .overlay(alignment: .bottomLeading) {
                    Text(String(localized: "\(model.daysLeft(item)) 天"))
                        .font(.system(.caption2, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(4)
                }
                .overlay(alignment: .topTrailing) {
                    if on {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3).symbolRenderingMode(.palette).foregroundStyle(.black, Color.labRed)
                            .padding(5)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "\(item.photo.name)，还剩 \(model.daysLeft(item)) 天"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button {
                model.restoreFromTrash(targets)
                selected = []
            } label: {
                Text(selected.isEmpty ? String(localized: "全部恢复") : String(localized: "恢复 \(selected.count) 张"))
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.labRed, in: Capsule()).foregroundStyle(.black)
            }
            Button { confirmingDelete = true } label: {
                Text(selected.isEmpty ? String(localized: "全部删除") : String(localized: "删除 \(selected.count) 张"))
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.white.opacity(0.1), in: Capsule()).foregroundStyle(Color.labCream)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.bottom, 12)
    }
}
