//  PhotoLibraryView+Banners.swift — the wall's banners: a newer version, shots to cull, the copied recipe.
//  Split out of PhotoLibraryView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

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
            Menu {
                Button { updates.openSideStore() } label: { Label(String(localized: "在 SideStore 里更新"), systemImage: "arrow.triangle.2.circlepath") }
                Button { updates.openPage() } label: { Label(String(localized: "在 GitHub 下载"), systemImage: "safari") }
            } label: {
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

    /// Shots from the camera that have waited days without an export.
    func cullBanner(_ r: (count: Int, bytes: Int64, soon: Int)) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "camera")
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Color.labCream.opacity(0.7))
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: String(localized: "%d 张拍了 %d 天以上还没导出 · %.1f GB"), r.count, ViewModel.cullReminderDays,
                            Double(r.bytes) / 1_073_741_824))
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(Color.labCream)
                if r.soon > 0 {
                    Text(String(localized: "其中 \(r.soon) 张将在 1 天内自动删除"))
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
        HStack(spacing: 8) {
            Image(systemName: "doc.on.doc.fill")
                .font(.system(.caption2, weight: .semibold))
                .foregroundStyle(Color.labCream.opacity(0.58))
            Text(String(localized: "剪贴板配方"))
                .font(.system(.caption2, weight: .semibold))
                .foregroundStyle(Color.labCream.opacity(0.48))
            Text(model.filmName(for: recipe.filmID))
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(Color.labCream.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            // Which parts a paste writes (选择性复制): all of them, or how many.
            Button { choosingPasteParts = true } label: {
                HStack(spacing: 3) {
                    Text(model.clipboardGroups.count == RecipeGroup.allCases.count ? String(localized: "全部内容")
                         : String(localized: "\(model.clipboardGroups.count) 项内容"))
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .font(.system(.caption2, weight: .semibold))
                .foregroundStyle(Color.labRed)
                .padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "选择粘贴哪些内容"))
            Text(selecting ? String(localized: "选好后点下方粘贴") : String(localized: "长按照片粘贴"))
                .font(.system(.caption2, weight: .medium))
                .foregroundStyle(Color.labCream.opacity(0.5))
                .lineLimit(1)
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
        .frame(height: 40)
        .labGlass(in: Capsule())
    }
}
