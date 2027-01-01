//  ClipsView.swift — 视频冲洗: the videos shot on film, each with what can be done to it now; and the wall's card that leads there.

import SwiftUI

struct ClipsView: View {
    var model: ViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: UUID?

    var body: some View {
        let clips = model.capture.recorded, waiting = clips.filter { $0.printed == nil && !model.capture.clipQueue.contains($0.id) }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(String(localized: "原片逐帧过一遍引擎，颗粒、光晕和颜色都和照片一样。冲的时候可以去翻照片，编辑或拍照时它会先让开；离开 App 会停下，回来接着冲。"))
                        .font(.footnote).foregroundStyle(Color.labDim)
                    ForEach(clips) { row($0) }
                }
                .padding(16)
            }
            .staysInContent()
            .overlay { if clips.isEmpty { Text(String(localized: "没有等着冲洗的视频")).font(.headline).foregroundStyle(Color.labDim) } }
            .background(Color.labInk.ignoresSafeArea())
            .navigationTitle(String(localized: "视频冲洗"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(String(localized: "完成")) { dismiss() } }
                if waiting.count > 1 {
                    ToolbarItem(placement: .topBarLeading) { Button(String(localized: "全部冲洗")) { model.developClips(waiting.reversed().map(\.id)) } }
                }
            }
        }
        .tint(Color.labRed)
        .labSheetBackground()
        .libraryNote(model)
        .task { for c in clips { await model.makeStill(c.id) } }
    }

    private func row(_ c: FilmClip) -> some View {
        let queued = model.capture.clipQueue.contains(c.id), under = model.capture.clipQueue.first == c.id
        return HStack(alignment: .top, spacing: 12) {
            ClipStill(model: model, clip: c).frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "\(model.shortFilmName(for: c.look.filmStock)) · \(Self.time(c.seconds))")
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.labCream)
                Text(verbatim: "\(VideoSettings.Size(rawValue: c.size)?.title ?? "") · \(c.fps) · \(VideoSettings.Codec(rawValue: c.codec)?.title ?? "") · \(VideoSettings.Space(rawValue: c.space)?.title ?? "")")
                    .font(.caption2).foregroundStyle(Color.labDim)
                Text(c.taken, format: .dateTime.month().day().hour().minute()).font(.caption2).foregroundStyle(Color.labDim)
                if under { ClipProgressLine(model: model).padding(.top, 2) } else { state(c, queued: queued) }
                HStack(spacing: 8) {
                    if queued {
                        Button { model.pauseClip(c.id) } label: { BannerWord(String(localized: "暂停"), strong: false) }
                    } else if c.printed == nil {
                        Button { model.developClips([c.id]) } label: { BannerWord(model.begun(c) ? String(localized: "接着冲") : String(localized: "冲洗")) }
                    }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
            Menu {
                Button { ShareController.present(url: model.originalURL(c)) {} } label: { Label(String(localized: "分享原片"), systemImage: "square.and.arrow.up") }
                if c.printed != nil {
                    Button { model.developClips([c.id]) } label: { Label(String(localized: "再冲一遍"), systemImage: "arrow.counterclockwise") }
                }
                Button(role: .destructive) { deleting = c.id } label: { Label(String(localized: "删除原片…"), systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.system(.footnote, weight: .semibold)).foregroundStyle(Color.labCream.opacity(0.7)).frame(width: 36, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(String(localized: "更多"))
            .confirmationDialog(String(localized: "删除这段原片？"), isPresented: Binding(get: { deleting == c.id }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button(String(localized: "删除"), role: .destructive) { model.removeClip(c.id) }
            } message: {
                Text(c.printed == nil ? String(localized: "它还没冲成视频，删掉后找不回来。") : String(localized: "冲好的视频还在“照片”里，不受影响。"))
            }
        }
        .buttonStyle(.plain)
        .padding(12)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func state(_ c: FilmClip, queued: Bool) -> some View {
        let days = ViewModel.negativeKeepDays
        let words = c.problem ?? (c.printed != nil ? (days > 0 ? String(localized: "已存到“照片”，原片留 \(days) 天") : String(localized: "已存到“照片”"))
                                  : queued ? String(localized: "排着队") : model.begun(c) ? String(localized: "冲了一部分") : String(localized: "还没冲"))
        return Text(words).font(.caption).foregroundStyle(c.problem != nil ? Color.labRed : Color.labCream.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
    }

    static func time(_ s: Double) -> String { String(format: "%d:%02d", Int(s.rounded()) / 60, Int(s.rounded()) % 60) }
}

/// How far the one under way is. On its own: it changes with every frame.
struct ClipProgressLine: View {
    var model: ViewModel

    var body: some View {
        let p = model.capture.clipProgress ?? ClipProgress()
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: Double(p.done), total: Double(max(p.of, 1))).tint(Color.labRed)
            Text(words(p)).font(.caption2.monospacedDigit()).foregroundStyle(Color.labDim)
        }
    }

    private func words(_ p: ClipProgress) -> String {
        guard p.of > 0 else { return String(localized: "正在读原片") }
        if p.waiting {
            return ProcessInfo.processInfo.thermalState == .critical ? String(localized: "\(p.done * 100 / p.of)% · 手机太热，凉一点接着冲")
                : String(localized: "\(p.done * 100 / p.of)% · 先让开，等照片或相机用完")
        }
        if p.done >= p.of { return String(localized: "正在合成，存进“照片”") }
        guard let left = p.left else { return "\(p.done * 100 / p.of)%" }
        return left < 90 ? String(localized: "\(p.done * 100 / p.of)% · 还要约 \(max(1, Int(left))) 秒") : String(localized: "\(p.done * 100 / p.of)% · 还要约 \(Int((left / 60).rounded())) 分钟")
    }
}

struct ClipStill: View {
    var model: ViewModel
    let clip: FilmClip

    var body: some View {
        Color.white.opacity(0.08)
            .overlay {
                if let still = model.capture.clipStills[clip.id] { Image(uiImage: still).resizable().scaledToFill() } else {
                    Image(systemName: "film").foregroundStyle(Color.labCream.opacity(0.4))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
            .task {
                guard model.capture.clipStills[clip.id] == nil else { return }
                model.capture.clipStills[clip.id] = UIImage(contentsOfFile: model.stillURL(clip).path)
            }
    }
}

/// On the wall while something waits or is under way.
struct ClipCard: View {
    var model: ViewModel

    var body: some View {
        let waiting = model.capture.recorded.filter { $0.printed == nil }
        if let first = waiting.first(where: { $0.id == model.capture.clipQueue.first }) ?? waiting.first {
            let busy = !model.capture.clipQueue.isEmpty
            HStack(spacing: 12) {
                ClipStill(model: model, clip: first).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(waiting.count == 1 ? String(localized: "\(model.shortFilmName(for: first.look.filmStock)) 视频 · \(ClipsView.time(first.seconds))") : String(localized: "\(waiting.count) 段视频等着冲洗"))
                        .foregroundStyle(Color.labCream)
                    if busy { ClipProgressLine(model: model) } else {
                        Text(first.problem ?? String(localized: "冲好会存进“照片”")).font(.system(.caption2, weight: .medium)).foregroundStyle(Color.labDim)
                    }
                }
                .font(.system(.caption, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if !busy, waiting.count == 1 {
                    Button { model.developClips([first.id]) } label: { BannerWord(model.begun(first) ? String(localized: "接着冲") : String(localized: "冲洗")) }
                }
                Button { model.capture.clipsRequested = true } label: { BannerWord(String(localized: "查看"), strong: waiting.count > 1 && !busy) }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .labGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}
