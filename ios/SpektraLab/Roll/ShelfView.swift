//  ShelfView.swift — 胶卷架: the page where the finished rolls wait, on its side like the film camera's and the darkroom's.

import RealityKit
import SwiftUI

struct ShelfView: View {
    let model: ViewModel
    /// The roll that has just come out of the camera.
    let new: FilmRoll.ID?
    /// The one that was in the darkroom last.
    let was: FilmRoll.ID?
    let close: () -> Void, toCamera: () -> Void
    @State private var stage = ShelfStage()
    /// 扔掉 was tapped: it asks. Its answers stand elsewhere, so that a double tap throws nothing away.
    @State private var throwing: FilmRoll.ID?
    @State private var note: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        SidewaysPage { size, edges, _ in
            ZStack {
                SceneView(world: stage.ready ? stage.world : nil) { [stage] in stage.tick($0) }
                    .task { stage.model = model; stage.size = size; await stage.build(new: new, was: was) }
                .allowsHitTesting(false)
                .opacity(stage.ready ? 1 : 0)
                .animation(.easeOut(duration: 0.6), value: stage.ready)
                if !stage.ready, stage.failed == nil { Image(systemName: "film").font(.system(.title)).foregroundStyle(Color.labDim).symbolEffect(.pulse).accessibilityLabel(String(localized: "正在打开")) }
                touch
                chrome.padding(edges).padding(EdgeInsets(top: 14, leading: 12, bottom: 14, trailing: 12))
                if let failed = stage.failed { Text(failed).font(.system(.footnote)).foregroundStyle(Color.labCream).padding() }
            }
            .onChange(of: size, initial: true) { stage.size = size }
        }
        .onAppear { stage.wake() }
        .onDisappear { stage.sleep() }
        .onChange(of: phase) { _, now in if now == .active { stage.wake() } }
        .onChange(of: model.capture.waiting.map(\.id)) { stage.arrange() }
        .onChange(of: stage.chosen) { throwing = nil }
        .onChange(of: model.capture.atLab) { was, now in
            guard let was, now != was, !model.capture.rolls.contains(where: { $0.id == was }) else { return }
            let words = String(localized: "冲印店冲好了，照片都在底片页")
            withAnimation { note = words }
            Task { try? await Task.sleep(for: .seconds(6)); if note == words { withAnimation { note = nil } } }
        }
    }

    private var touch: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { stage.moved($0.location, from: $0.startLocation) }
                .onEnded { if stage.ended($0.location, ahead: $0.predictedEndLocation) { open() } })
            .accessibilityElement()
            .accessibilityLabel(String(localized: "胶卷架"))
            .accessibilityValue([stage.roll.map { model.filmName(for: $0.film) }, words].compactMap(\.self).joined(separator: ", "))
            .accessibilityAdjustableAction { stage.step($0 == .increment ? 1 : -1) }
    }

    private var chrome: some View {
        VStack {
            HStack(alignment: .top) {
                RollIcon(symbol: "xmark", label: String(localized: "关闭"), action: close)
                Text(String(localized: "胶卷架")).font(.system(.footnote, weight: .semibold)).foregroundStyle(Color.labCream)
                    .padding(.horizontal, 16).frame(height: 44)
                    .labGlassNote(in: Capsule())
                    .accessibilityHidden(true)
                Spacer()
                if let said = model.capture.atLab == nil ? note : String(localized: "冲印店正在冲洗，照片会一张张出现在底片页") {
                    HStack(spacing: 10) {
                        if model.capture.atLab != nil { ProgressView().tint(Color.labCream) }
                        Text(said).font(.system(.footnote, weight: .medium)).foregroundStyle(Color.labCream)
                    }
                    .padding(.horizontal, 18).frame(minHeight: 44)
                    .labGlassNote(in: Capsule())
                    .id(said)
                    .transition(.opacity)
                }
            }
            .animation(.snappy, value: model.capture.atLab)
            Spacer()
            if stage.ready {
                RollFoot(hint: RollHint(text: words, show: nil)) {
                    if let r = stage.roll {
                        if throwing == r.id { RollCorner(title: String(localized: "取消"), symbol: "arrow.uturn.backward") { throwing = nil } }
                        else { RollCorner(title: String(localized: "扔掉…"), symbol: "trash") { throwing = r.id } }
                    }
                } right: {
                    if let r = stage.roll, throwing == r.id {
                        RollCorner(title: String(localized: "扔掉"), symbol: "trash", strong: true) { throwing = nil; stage.sounds.play(.slip); model.putAway(r.id) }
                    } else if let r = stage.roll {
                        RollCorner(title: r.developed ? DarkroomView.restWord(r, slide: model.isSlide(r)) : String(localized: "送冲印店"), symbol: "storefront") { Task { await model.lab(r.id) } }
                            .disabled(model.capture.atLab != nil).opacity(model.capture.atLab == nil ? 1 : 0.4)
                        RollCorner(title: r.developed ? String(localized: "去印照片") : r.tank != nil ? String(localized: "接着冲") : String(localized: "去冲胶卷"), symbol: "drop", strong: true, action: open)
                    } else {
                        RollCorner(title: String(localized: "去拍一卷"), symbol: "camera", strong: true, action: toCamera)
                    }
                }
                .animation(.snappy, value: stage.chosen)
                .animation(.snappy, value: throwing)
                .transition(.opacity)
            }
        }
    }

    private func open() {
        guard let id = stage.chosen else { return }
        stage.take { model.capture.darkroomRequested = id }
    }

    private var words: String {
        guard let r = stage.roll else { return String(localized: "架子空着。拍完的胶卷取出来，可以先放在这里") }
        let left = r.left.count
        if throwing == r.id { return String(localized: "还有 \(left) 张没印成照片，扔掉后找不回来。已经印好的不受影响。") }
        if r.developed { return String(localized: "冲好了，还有 \(left) 张没印成照片") }
        return r.tank != nil ? String(localized: "冲到一半，可以接着冲") : String(localized: "拍了 \(left) 张，还没冲。不急，想冲再冲")
    }
}
