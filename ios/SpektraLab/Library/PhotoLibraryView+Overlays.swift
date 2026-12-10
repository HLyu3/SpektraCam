//  PhotoLibraryView+Overlays.swift — the empty state, the busy overlay and the toast. Split out of PhotoLibraryView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

extension PhotoLibraryView {
    // MARK: - empty, busy, toast

    var emptyState: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle()
                    .fill(Color.labRed.opacity(0.12))
                    .frame(width: 164, height: 164)
                    .blur(radius: 30)
                Circle()
                    .fill(Color.white.opacity(0.035))
                    .frame(width: 108, height: 108)
                Circle()
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    .frame(width: 108, height: 108)
                Image(systemName: "photo.stack")
                    .font(.system(.largeTitle, weight: .light))
                    .foregroundStyle(Color.labCream.opacity(0.86))
            }
            .frame(height: 172)

            VStack(spacing: 8) {
                Text(String(localized: "把一组照片带进来"))
                    .font(.title2.weight(.semibold))
                    .tracking(-0.3)
                    .foregroundStyle(Color.labCream)
                Text(String(localized: "点开一张开始调色，返回后就是照片墙。\n长按照片复制配方，多选后一键粘贴。"))
                    .font(.footnote)
                    .foregroundStyle(Color.labCream.opacity(0.5))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            VStack(spacing: 10) {
                PhotosPicker(selection: $pickerItems,
                             maxSelectionCount: 100,
                             matching: .images,
                             photoLibrary: .shared()) {
                    Label(String(localized: "从相册添加照片"), systemImage: "photo.on.rectangle.angled")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .foregroundStyle(.white)
                        .labGlassTint(Color.labRed.opacity(0.16), in: Capsule())
                }
                .tint(Color.labCream)

                Button {
                    showingFileImporter = true
                } label: {
                    Label(String(localized: "从文件导入 RAW / JPEG"), systemImage: "folder.badge.plus")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.labCream.opacity(0.82))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .labGlassInteractive(in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 310)
            .padding(.top, 28)

            Text(String(localized: "支持 JPEG · HEIC · DNG 及大多数相机 RAW"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.labCream.opacity(0.5))
                .padding(.top, 14)
            if !model.trash.isEmpty {
                Button { showingTrash = true } label: {
                    Label(String(localized: "最近删除 \(model.trash.count)"), systemImage: "trash")
                        .font(.footnote.weight(.semibold))
                }
                .padding(.top, 18)
            }
        }
        .padding(.top, 20)
        .frame(minHeight: 500)
        .frame(maxWidth: .infinity)
    }

    func busyOverlay(_ text: String) -> some View {
        ZStack {
            Color.black.opacity(0.20).ignoresSafeArea()
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(Color.labCream)
                Text(text)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.labCream)
            }
            .padding(.horizontal, 22)
            .frame(minHeight: 58)
            .labGlass(in: Capsule())
            .shadow(color: .black.opacity(0.32), radius: 24, y: 10)
        }
    }

    func toast(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(Color.labCream)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 17)
            .frame(minHeight: 40)
            .labGlass(in: Capsule())
            .shadow(color: .black.opacity(0.32), radius: 20, y: 8)
        .allowsHitTesting(false)
    }
}
