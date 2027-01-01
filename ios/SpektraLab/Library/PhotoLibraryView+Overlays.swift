//  PhotoLibraryView+Overlays.swift — the empty state, the busy overlay and the note (`libraryNote`). Split out of PhotoLibraryView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

extension PhotoLibraryView {
    // MARK: - empty, busy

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
                        .foregroundStyle(.black)
                        .labGlassTint(Color.labRed, in: Capsule())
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
            if !model.capture.recorded.isEmpty { clipsChip.padding(.top, 18) }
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

    /// A filter or an album with nothing in it. A filter is remembered, so the app can open on one: a black page looked
    /// like lost photos.
    func empty(_ title: String, showAll: (() -> Void)?) -> some View {
        VStack(spacing: 6) {
            Text(String(localized: "“\(title)”里没有照片"))
                .font(.subheadline)
                .foregroundStyle(Color.labCream.opacity(0.6))
            if let showAll {
                Button(String(localized: "显示全部照片"), action: showAll)
                    .font(.subheadline.weight(.semibold))
                    .tint(Color.labRed)
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 320)
    }

    /// New photos that are not where one looks for them, said beside the camera button: this filter leaves them out (an import
    /// or a pair made under RAW was nowhere to be seen), or the wall's order puts them far down (an old photo by its date).
    @ViewBuilder var freshNote: some View {
        if !fresh.isEmpty, !selecting {
            let hidden = model.library.count { fresh.contains($0.id) && !(showingSystemPhotos ? $0.assetID != nil : matches($0, filter)) }
            if hidden > 0 {
                note(String(localized: "新加入的 \(hidden) 张不在“\(filterTitle)”里"), String(localized: "显示全部")) { filter = "all" }
            } else if case let down = freshBelow, let first = down.first {
                note(sort == "shot" ? String(localized: "新加入的 \(down.count) 张按拍摄时间排在后面") : String(localized: "新加入的 \(down.count) 张排在后面"),
                     String(localized: "去看")) {
                    going = (first.id, (going?.turn ?? 0) + 1)
                    let photos = visiblePhotos, at = photos.firstIndex { $0.id == first.id } ?? 0
                    fresh.subtract(photos[at..<min(at + screenful, photos.count)].map(\.id))     // seen with it; the next ones are still to go to
                }
            }
        }
    }

    /// The photos in whole rows under the header, the wall at its top (the window's size is without its safe areas).
    private var screenful: Int {
        let n = LabLayout.tilesPerRow(level.wrappedValue, width: windowSize.width)
        return n * max(Int((windowSize.height - 220) * CGFloat(n) / max(windowSize.width, 1)), 1)
    }

    /// The new photos past the wall's first screen. A copy stands beside its photo, which is being looked at.
    private var freshBelow: [LibraryPhoto] {
        guard !showingSystemPhotos, sort != "added" || oldestFirst else { return [] }
        return visiblePhotos.dropFirst(screenful).filter { fresh.contains($0.id) && $0.variantOf == nil }
    }

    private func note(_ text: String, _ action: String, _ run: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button { withAnimation(.snappy(duration: 0.2), run) } label: {
                HStack(spacing: 10) {
                    Text(text)
                        .foregroundStyle(Color.labCream)
                        .multilineTextAlignment(.leading)
                    Text(action).fontWeight(.semibold).foregroundStyle(Color.labRed).fixedSize()
                }
                .padding(.leading, 17).padding(.vertical, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            Button { withAnimation(.snappy(duration: 0.2)) { fresh = [] } } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Color.labDim)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(String(localized: "关闭"))
        }
        .font(.footnote.weight(.medium))
        .lineLimit(3)
        .buttonStyle(.plain)
        .labGlassNote(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.32), radius: 20, y: 8)
        .accessibilityElement(children: .contain)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .padding(EdgeInsets(top: 0, leading: 14, bottom: 6, trailing: sideRail ? 14 : 100))
        .transition(.opacity)
        .zIndex(3)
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
            .labGlassNote(in: Capsule())
            .shadow(color: .black.opacity(0.32), radius: 24, y: 10)
        }
    }

}

/// What the app has to say (`libraryMessage`), for three seconds.
private struct LibraryNote: ViewModifier {
    var model: ViewModel
    var edge: Edge
    var inset: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay(alignment: edge == .top ? .top : .bottom) {
                if let text = model.libraryMessage {
                    Text(text)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.labCream)
                        .lineLimit(3)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 8)
                        .frame(minHeight: 40)
                        .labGlassNote(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: .black.opacity(0.32), radius: 20, y: 8)
                        .padding(.horizontal, 20)
                        .padding(edge == .top ? .top : .bottom, inset)
                        .allowsHitTesting(false)
                        .transition(.move(edge: edge).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.22), value: model.libraryMessage)
            .task(id: model.libraryMessage) {
                guard model.libraryMessage != nil else { return }
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { model.clearLibraryMessage() }        // cancelled: a newer note is up
            }
    }
}

extension View {
    /// The app's notes over this page: at the foot of the wall, at the head of every page that covers it (a shot the
    /// camera could not keep was said on the wall behind it).
    func libraryNote(_ model: ViewModel, at edge: Edge = .top, inset: CGFloat = 66) -> some View {
        modifier(LibraryNote(model: model, edge: edge, inset: inset))
    }
}
