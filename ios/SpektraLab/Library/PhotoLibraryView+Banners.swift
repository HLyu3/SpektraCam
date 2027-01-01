//  PhotoLibraryView+Banners.swift — the wall's banners: a newer version, shots to cull, the copied recipe.
//  Split out of PhotoLibraryView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Where a newer version is to be had: in the wall's banner and under Settings › 检查更新.
struct UpdateButtons: View {
    let updates: UpdateCheck
    var body: some View {
        Button { updates.openSideStore() } label: { Label(String(localized: "在 SideStore 里更新"), systemImage: "arrow.triangle.2.circlepath") }
        Button { updates.openPage() } label: { Label(String(localized: "在 GitHub 下载"), systemImage: "safari") }
    }
}

extension PhotoLibraryView {
    /// A newer Spektra Cam is out: update in SideStore or download it.
    func updateBanner(_ u: UpdateCheck.Release) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Color.labRed)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "有新版本 \(u.version)"))
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(Color.labCream)
                if !u.notes.isEmpty {
                    Text(u.notes)
                        .font(.system(.caption2, weight: .medium))
                        .foregroundStyle(Color.labCream.opacity(0.6))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            Button(String(localized: "跳过")) { updates.skip() }
                .font(.system(.caption2, weight: .medium))
                .foregroundStyle(Color.labCream.opacity(0.5))
            Menu { UpdateButtons(updates: updates) } label: {
                Text(String(localized: "去更新"))
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Color.labCream, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .labGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// The film camera's pictures, which are not here yet.
    func rollBanner(_ r: (film: String, taken: Int, length: Int, over: Bool)) -> some View {
        HStack(spacing: 12) {
            if let film = model.catalog.stock(r.film) { StockArtwork(stock: film).frame(width: 40, height: 48) }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.filmName(for: r.film)).foregroundStyle(Color.labCream) + Text(verbatim: " · ").foregroundStyle(Color.labDim)
                    + Text(String(localized: "已拍 \(r.taken) / \(r.length) 张")).foregroundStyle(Color.labRed)
                Text(String(localized: "这卷还在胶片相机里，拍完取出来，冲好才能看到照片"))
                    .font(.system(.caption2, weight: .medium)).foregroundStyle(Color.labDim)
            }
            .font(.system(.caption, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button { model.shootRequested = .film } label: { BannerWord(r.over ? String(localized: "去取出来") : String(localized: "接着拍")) }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .labGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// A roll that is out of the film camera: one thing on the wall until its pictures are printed.
    func filmBanner(_ r: FilmRoll) -> some View {
        let all = r.shots.count, left = r.left.count, busy = model.capture.atLab == r.id
        return HStack(spacing: 12) {
            if let film = model.catalog.stock(r.film) { StockArtwork(stock: film).frame(width: 40, height: 48) }
            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.filmName(for: r.film)).foregroundStyle(Color.labCream) + Text(verbatim: " · ").foregroundStyle(Color.labDim)
                        + Text(r.developed ? String(localized: "已印 \(all - left) / \(all) 张") : String(localized: "\(all) 张，还没冲洗")).foregroundStyle(Color.labRed)
                    Text(busy ? String(localized: "冲印店正在冲洗，照片会一张张出现在下面") : r.developed ? String(localized: "底片冲好了，挑几张印成照片") : String(localized: "自己进暗房冲，或者交给冲印店"))
                        .font(.system(.caption2, weight: .medium)).foregroundStyle(Color.labDim)
                }
                .font(.system(.caption, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                if !busy {
                    HStack(spacing: 8) {
                        Button { model.capture.darkroomRequested = r.id } label: { BannerWord(r.developed ? String(localized: "去印照片") : String(localized: "去冲胶卷")) }
                        Button { Task { await model.lab(r.id) } } label: { BannerWord(r.developed ? DarkroomView.restWord(r, slide: model.isSlide(r)) : String(localized: "送冲印店"), strong: false) }
                            .disabled(model.capture.atLab != nil).opacity(model.capture.atLab == nil ? 1 : 0.4)
                    }
                }
            }
            Spacer(minLength: 0)
            if busy { ProgressView().tint(Color.labCream) } else {
                Menu {
                    Button(role: .destructive) { throwing = r.id } label: { Label(String(localized: "扔掉这卷…"), systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(.footnote, weight: .semibold)).foregroundStyle(Color.labCream.opacity(0.7)).frame(width: 36, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: "更多"))
                .confirmationDialog(String(localized: "扔掉这卷胶卷？"), isPresented: Binding(get: { throwing == r.id }, set: { if !$0 { throwing = nil } }), titleVisibility: .visible) {
                    Button(String(localized: "扔掉"), role: .destructive) { model.putAway(r.id) }
                } message: {
                    Text(left == 0 ? "" : String(localized: "还有 \(left) 张没印成照片，扔掉后找不回来。已经印好的不受影响。"))
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .labGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Several rolls: the shelf they stand on.
    func shelfBanner(_ rolls: [FilmRoll]) -> some View {
        let raw = rolls.filter { !$0.developed }.count, films = rolls.suffix(3).compactMap { model.catalog.stock($0.film) }
        return Button { model.capture.shelfRequested = true } label: {
            HStack(spacing: 12) {
                HStack(spacing: -16) { ForEach(films.indices, id: \.self) { StockArtwork(stock: films[$0]).frame(width: 40, height: 48) } }
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "架子上有 \(rolls.count) 卷胶卷")).foregroundStyle(Color.labCream)
                    Text(raw == 0 ? String(localized: "都冲好了，挑几张印成照片") : raw == rolls.count ? String(localized: "都还没冲。不急，想冲再冲") : String(localized: "\(raw) 卷还没冲，\(rolls.count - raw) 卷冲好了"))
                        .font(.system(.caption2, weight: .medium)).foregroundStyle(Color.labDim)
                }
                .font(.system(.caption, weight: .semibold))
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                BannerWord(String(localized: "去看看"))
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .labGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// Shots from the camera that have waited days without an export.
    func cullBanner(_ r: (count: Int, bytes: Int64, soon: Int)) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "camera")
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Color.labCream.opacity(0.7))
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: String(localized: "%d 张拍了 %d 天以上还没导出 · %@"), r.count, ViewModel.cullReminderDays,
                            ExportSheet.format(bytes: r.bytes)))
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(Color.labCream)
                if r.soon > 0 {
                    Text(String(localized: "其中 \(r.soon) 张将在 1 天内移到“最近删除”"))
                        .font(.system(.caption2, weight: .medium))
                        .foregroundStyle(Color.labRed)
                }
            }
            Spacer(minLength: 4)
            Button(String(localized: "稍后")) { model.snoozeCullReminder() }
                .font(.system(.caption2, weight: .medium))
                .foregroundStyle(Color.labCream.opacity(0.5))
            Button { culling = true } label: {
                Text(String(localized: "去挑片"))
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Color.labCream, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .labGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    func clipboardBanner(_ recipe: PhotoRecipe) -> some View {
        let parts = model.clipboardGroups.count == RecipeGroup.allCases.count ? String(localized: "全部内容")
            : String(localized: "\(model.clipboardGroups.count) 项内容")
        return HStack(spacing: 8) {
            Image(systemName: "doc.on.doc.fill")
                .font(.system(.caption2, weight: .semibold))
                .foregroundStyle(Color.labCream.opacity(0.58))
                .accessibilityHidden(true)
            // The hint under the name: in one row a small phone cut both.
            VStack(alignment: .leading, spacing: 1) {
                Text(String(localized: "已复制配方 · \(model.filmName(for: recipe.filmID))"))
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(Color.labCream.opacity(0.92))
                    .minimumScaleFactor(0.75)
                Text(selecting ? String(localized: "选好后点下方粘贴") : String(localized: "长按照片粘贴"))
                    .font(.system(.caption2, weight: .medium))
                    .foregroundStyle(Color.labCream.opacity(0.5))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            // Which parts a paste writes (选择性复制): all of them, or how many.
            Button { choosingPasteParts = true } label: {
                HStack(spacing: 3) {
                    Text(parts)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .font(.system(.caption2, weight: .semibold))
                .foregroundStyle(Color.labRed)
                .padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "选择粘贴哪些内容"))
            .accessibilityValue(parts)
            Button { model.clearClipboard() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(.callout))
                    .foregroundStyle(Color.labCream.opacity(0.55))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "清除复制的配方"))
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 44)
        .labGlass(in: Capsule())
    }
}

/// The word that is a card's button.
struct BannerWord: View {
    let word: String
    var strong = true
    init(_ word: String, strong: Bool = true) { (self.word, self.strong) = (word, strong) }

    var body: some View {
        Text(word).font(.system(.caption, weight: .semibold))
            .foregroundStyle(strong ? Color.black : Color.labCream)
            .padding(.horizontal, 12).frame(height: 30)
            .background(strong ? Color.labCream : Color.white.opacity(0.12), in: Capsule())
            .padding(.vertical, 7).contentShape(Rectangle()).padding(.vertical, -7)       // 44 to the finger
    }
}
