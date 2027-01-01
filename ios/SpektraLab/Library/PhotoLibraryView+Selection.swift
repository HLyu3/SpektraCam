//  PhotoLibraryView+Selection.swift — the floating selection bars (底片 and 系统相册) and their actions. Split out of PhotoLibraryView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

extension PhotoLibraryView {
    // MARK: - selection

    var selectionBar: some View {
        VStack(spacing: 11) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selected.isEmpty ? String(localized: "选择照片") : String(localized: "已选 \(selected.count) 张"))
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.labCream)
                        .contentTransition(.numericText())
                    Text(model.clipboardRecipe.map { String(localized: "已复制配方 · \(model.filmName(for: $0.filmID))") } ?? String(localized: "长按照片可复制配方"))
                        .lineLimit(1)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.labCream.opacity(0.5))
                }
                Spacer()
                Menu {
                    StarChoices { n in
                        model.rate(selected, n)
                        model.libraryMessage = n == 0 ? String(localized: "已去掉 \(selected.count) 张的星级") : String(localized: "已给 \(selected.count) 张评 \(n) 星")
                    }
                } label: {
                    Image(systemName: "star")
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(Color.labCream)
                        .padding(.horizontal, 13)
                        .frame(height: 32)
                        .background(Color.white.opacity(0.16), in: Capsule())
                }
                .disabled(selected.isEmpty)
                .accessibilityLabel(String(localized: "星级"))
                let all = !selectablePhotoIDs.isEmpty && selected == selectablePhotoIDs
                Button {
                    selected = all ? [] : selectablePhotoIDs
                } label: {
                    Text(all ? String(localized: "取消全选") : String(localized: "全选"))
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(Color.labCream)
                        .padding(.horizontal, 13)
                        .frame(height: 32)
                        .background(Color.white.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            // One row of equal tiles, icon over word, as Photos' toolbar (2026-11-17: mixed capsules and circles in one
            // row squeezed 粘贴配方 until it was cut off).
            HStack(spacing: 6) {
                if selected.count == 2 {
                    Button {
                        let ids = model.library.map(\.id).filter { selected.contains($0) }
                        comparing = Comparing(ids: ids)
                    } label: { BarTile(title: String(localized: "对比"), symbol: "rectangle.split.1x2") }
                    Button {
                        let ids = model.library.map(\.id).filter { selected.contains($0) }
                        // The wall is newest first; a strip reads left to right, oldest first.
                        pairing = Composing(spec: PairSpec(left: ids[1], right: ids[0]))
                    } label: { BarTile(title: String(localized: "双拼"), symbol: "rectangle.split.2x1") }
                    Button {
                        let ids = model.library.map(\.id).filter { selected.contains($0) }
                        doubling = Composing(spec: DoubleSpec(bottom: ids[1], top: ids[0]))
                    } label: { BarTile(title: String(localized: "多重曝光"), symbol: "square.2.layers.3d") }
                }
                if selected.count == 1, let id = selected.first {
                    Button { copyRecipe(from: id) } label: { BarTile(title: String(localized: "复制配方"), symbol: "doc.on.doc") }
                }
                Button { paste() } label: { BarTile(title: String(localized: "粘贴配方"), symbol: "doc.on.clipboard") }
                    .disabled(selected.isEmpty || model.clipboardRecipe == nil)
                if !model.savedRecipes.isEmpty {
                    recipeMenu {
                        let ids = selected
                        await model.applyRecipe($0.recipe, to: ids)
                        selected.removeAll()
                        selecting = false
                    }
                    .disabled(selected.isEmpty)
                }
                // 批量导出 (the selection only — an "everything edited" item was misread, the owner, 2026-11-17).
                askingExport(Button { exportQuestion = model.library.map(\.id).filter { selected.contains($0) } } label: {
                    BarTile(title: String(localized: "导出"), symbol: "square.and.arrow.up")
                }
                .disabled(selected.isEmpty))
                askingDelete(Button {
                    deleteIDs = selected
                    showingDelete = true
                } label: { BarTile(title: String(localized: "删除"), symbol: "trash", destructive: true) }
                .disabled(selected.isEmpty), whileSelecting: true)
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        // A dark base under the glass: over bright photos the glass alone washed the buttons out.
        .labGlassNote(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.36), radius: 26, y: 12)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    /// Selection in the 系统相册 view: the picked photos are linked when an action needs them.
    var photosSelectionBar: some View {
        let count = selectedAssets.count
        return VStack(spacing: 11) {
        HStack(spacing: 9) {
            Text(count == 0 ? String(localized: "选择照片") : String(localized: "已选 \(count) 张"))
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Color.labCream)
                .contentTransition(.numericText())
            Spacer(minLength: 4)
            // 全选 / 取消全选, as in 底片: every photo of the album shown.
            let allOn = count > 0 && count == photosFeed.assets?.count
            Button {
                // Read only when pressed: a library's every id at each redraw held up each tap.
                selectedAssets = allOn ? [] : photosFeed.assets.map { a in (0..<a.count).map { a.object(at: $0).localIdentifier } } ?? []
            } label: {
                Text(allOn ? String(localized: "取消全选") : String(localized: "全选"))
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(Color.labCream)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(Color.white.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        HStack(spacing: 6) {
            if count == 2 {
                barAction(String(localized: "双拼"), "rectangle.split.2x1") {
                    let ids = await model.linkAssets(selectedAssets)
                    if ids.count == 2 { pairing = Composing(spec: PairSpec(left: ids[0], right: ids[1])) }
                }
                barAction(String(localized: "多重曝光"), "square.2.layers.3d") {
                    let ids = await model.linkAssets(selectedAssets)
                    if ids.count == 2 { doubling = Composing(spec: DoubleSpec(bottom: ids[0], top: ids[1])) }
                }
            }
            if count == 1 {
                barAction(String(localized: "复制配方"), "doc.on.doc") {
                    if let id = await model.linkAssets(selectedAssets).first { model.copyRecipe(from: id) }
                    selectedAssets.removeAll()
                }
            }
            if !model.savedRecipes.isEmpty {
                recipeMenu {
                    let ids = await model.linkAssets(selectedAssets)
                    await model.applyRecipe($0.recipe, to: Set(ids))
                    selectedAssets.removeAll()
                    selecting = false
                }
                .disabled(count == 0)
            }
            barAction(String(localized: "删除"), "trash") {
                // Straight from Photos (iOS asks first; Recently Deleted keeps them 30 days).
                if await model.deleteFromPhotos(selectedAssets) { leaveSelecting() }
            }
            .disabled(count == 0)
            barAction(String(localized: "粘贴配方"), "doc.on.clipboard") {
                let ids = await model.linkAssets(selectedAssets)
                await model.pasteRecipe(to: Set(ids))
                selectedAssets.removeAll()
                selecting = false
            }
            .disabled(count == 0 || model.clipboardRecipe == nil)
        }
        .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        // The same dark base as 底片's bar: on glass alone, bright photos under it washed the buttons out.
        .labGlassNote(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.36), radius: 26, y: 12)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    /// Saved looks to put on the selection.
    func recipeMenu(_ apply: @escaping @MainActor (SavedRecipe) async -> Void) -> some View {
        Menu {
            Section(String(localized: "套用配方")) {
                ForEach(model.savedRecipes) { saved in
                    Button { Task { @MainActor in await apply(saved) } } label: {
                        Label { Text(saved.name); Text(model.filmName(for: saved.recipe.filmID)) } icon: {
                            Image(systemName: "wand.and.stars")
                        }
                    }
                }
            }
        } label: {
            BarTile(title: String(localized: "套用配方"), symbol: "wand.and.stars")
        }
    }

    func barAction(_ title: String, _ symbol: String, _ run: @escaping @MainActor () async -> Void) -> some View {
        Button { Task { @MainActor in await run() } } label: {
            BarTile(title: title, symbol: symbol, destructive: symbol == "trash")
        }
        .buttonStyle(.plain)
    }

    /// The selection is dealt with, as in Photos after a delete.
    func leaveSelecting() {
        selected.removeAll()
        selectedAssets.removeAll()
        selecting = false
    }

    func copyRecipe(from id: UUID) {
        selected.remove(id)
        model.copyRecipe(from: id)
    }

    func batchExport(_ ids: [UUID], replacingOld: Bool = false) {
        guard !ids.isEmpty else { return }
        selected.removeAll()
        selecting = false
        Task { @MainActor in _ = await model.exportPhotos(ids, replacingOld: replacingOld) }
    }

    func paste() {
        guard !selected.isEmpty, model.clipboardRecipe != nil else { return }
        let ids = selected.intersection(selectablePhotoIDs)
        guard !ids.isEmpty else { return }
        Task { @MainActor in
            await model.pasteRecipe(to: ids)
            selected.removeAll()
            selecting = false
        }
    }
}

extension View {
    /// 删除's question, on the button or the picture it is about: off 底片 only, or out of Photos too. `gone` once they are.
    func askingDelete(_ ids: Set<UUID>, _ model: ViewModel, isPresented: Binding<Bool>, gone: @escaping () -> Void) -> some View {
        // From Photos first (iOS asks once more), then from the library.
        func withPhotos(_ assets: [String]) {
            Task { @MainActor in
                guard await model.deleteFromPhotos(assets) else { return }
                model.trashPhotos(ids)
                gone()
            }
        }
        return self
        .confirmationDialog(ids.count == 1 ? String(localized: "删除这张照片？") : String(localized: "删除这些照片？"),
                            isPresented: isPresented,
                            titleVisibility: .visible) {
            let inPhotos = model.photosAssets(of: ids)
            Button(String(localized: "只从底片删除 \(ids.count) 张"), role: .destructive) {
                isPresented.wrappedValue = false       // before the selection goes, or the wall would ask as well
                model.trashPhotos(ids)
                gone()
            }
            let prints = model.printAssets(of: ids)
            // Only the exported prints, the originals left in Photos (an imported photo's original is the owner's own
            // picture; deleting both took it too).
            if !prints.isEmpty, prints.count < inPhotos.count {
                Button(String(localized: "同时删除导出的成片（\(prints.count) 张），保留原片"), role: .destructive) {
                    withPhotos(prints)
                }
            }
            if !inPhotos.isEmpty {
                // Also the originals / prints these have in Photos (iOS asks once more).
                Button(prints.isEmpty || prints.count == inPhotos.count
                       ? String(localized: "同时从“照片”删除（\(inPhotos.count) 张）")
                       : String(localized: "同时删除原片和成片（\(inPhotos.count) 张）"), role: .destructive) {
                    withPhotos(inPhotos)
                }
            }
            Button(String(localized: "取消"), role: .cancel) {}
        } message: {
            let inPhotos = model.photosAssets(of: ids), prints = model.printAssets(of: ids)
            Text(inPhotos.isEmpty
                 ? String(localized: "照片会移到底片的“最近删除”，\(ViewModel.trashKeepDays) 天内可以恢复，不影响系统相册。")
                 : prints.isEmpty || prints.count == inPhotos.count
                 ? String(localized: "这些照片在“照片”里还有原片或冲洗好的成片。“只从底片删除”不动“照片”，底片里的会移到“最近删除”；“同时从‘照片’删除”会把它们也移到“照片”的“最近删除”（iOS 会再确认一次，30 天内可恢复）。")
                 : String(localized: "这些照片在“照片”里还有原片或冲洗好的成片。“只从底片删除”不动“照片”，底片里的会移到“最近删除”；“保留原片”只删导出的成片；“同时删除”会把它们移到“最近删除”（iOS 会再确认一次，30 天内可恢复）。"))
        }
    }
}
