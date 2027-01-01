//  VideoSheet.swift — 视频格式: what this lens records, and with a roll loaded, when its film is developed.

import SwiftUI

struct VideoSheet: View {
    @Binding var choice: VideoSettings
    /// The choice as this lens can record it (`VideoSettings.fitted`).
    let now: VideoSettings
    let offer: VideoSettings.Offer

    var body: some View {
        NavigationStack {
            List {
                if now.film { film }
                Section {
                    ForEach(VideoSettings.Size.allCases, id: \.self) { s in
                        let rates = s == .uhd ? offer.rates4K : offer.rates1080
                        if !rates.isEmpty || (offer.rates4K.isEmpty && offer.rates1080.isEmpty) {
                            row(s.title, s == .uhd ? String(localized: "细节最多，文件大") : String(localized: "文件小，最稳当"),
                                on: now.size == s) { choice.size = s }
                        }
                    }
                } header: { Text(String(localized: "分辨率")) }
                Section {
                    let rates = now.size == .uhd ? offer.rates4K : offer.rates1080
                    ForEach(rates.isEmpty ? VideoSettings.rates : rates, id: \.self) { r in
                        row("\(r) fps", Self.rateNote(r), on: now.fps == r) { choice.fps = r }
                    }
                } header: { Text(String(localized: "帧率")) }
                Section {
                    ForEach(VideoSettings.Stabilization.allCases, id: \.self) { s in
                        row(s.title, Self.stabilizationNote(s), on: now.stabilization == s) { choice.stabilization = s }
                    }
                } header: { Text(String(localized: "防抖")) }
                if now.take == .later {
                    Section {
                        codec($choice.negativeCodec, now.negativeCodec, offer.codecs.filter { $0 != .h264 })
                        space($choice.negativeSpace, now.negativeSpace, offer.log)
                    } header: { Text(String(localized: "原片")) } footer: {
                        Text(String(localized: "约 \(Self.perMinute(now.bitRate)) 一分钟。\(room)"))
                    }
                }
                Section {
                    codec($choice.codec, now.codec, offer.codecs.filter { $0.holds(now.film ? now.printSpace : now.space) })
                    space($choice.space, now.film ? now.printSpace : now.space, now.film ? offer.spaces.filter { $0 == .rec709 || $0 == .p3 } : offer.spaces)
                } header: { Text(now.film ? String(localized: "成片") : String(localized: "编码和色彩空间")) } footer: {
                    Text(now.take == .later ? String(localized: "约 \(Self.perMinute(now.printBitRate)) 一分钟，冲好存进“照片”。")
                         : now.take == .live ? String(localized: "约 \(Self.perMinute(now.bitRate)) 一分钟。\(room)")
                         : String(localized: "约 \(Self.perMinute(now.bitRate)) 一分钟。\(room)") + " " + String(localized: "没装胶卷（或开着实景预览）：录的是相机原本的画面。"))
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(String(localized: "视频格式"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .lineLimit(nil)                    // the chip it hangs on has one line
        .preferredColorScheme(.dark)
    }

    private var film: some View {
        Section {
            if !offer.log.isEmpty {
                row(String(localized: "拍完再冲"), String(localized: "先录原片，再逐帧冲洗：颗粒、光晕、颜色都和照片一样，要等"), on: now.later) { choice.later = true }
            }
            row(String(localized: "实时"), String(localized: "录完就是成片，只有胶片的颜色和曝光，没有颗粒和光晕"), on: !now.later) { choice.later = false }
        } header: { Text(String(localized: "胶片")) } footer: {
            if offer.log.isEmpty { Text(String(localized: "这个镜头用这个规格录不了 Apple Log，不能拍完再冲。")) }
        }
    }

    private func codec(_ picked: Binding<VideoSettings.Codec>, _ now: VideoSettings.Codec, _ all: [VideoSettings.Codec]) -> some View {
        Picker(selection: Binding(get: { now }, set: { picked.wrappedValue = $0 })) {
            ForEach(all, id: \.self) { Text($0.title) }
        } label: { named(String(localized: "编码"), Self.codecNote(now)) }
    }

    private func space(_ picked: Binding<VideoSettings.Space>, _ now: VideoSettings.Space, _ all: [VideoSettings.Space]) -> some View {
        Picker(selection: Binding(get: { now }, set: { picked.wrappedValue = $0 })) {
            ForEach(all, id: \.self) { Text($0.title) }
        } label: { named(String(localized: "色彩空间"), Self.spaceNote(now)) }
    }

    private func named(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(Color.labCream)
            Text(note).font(.caption).foregroundStyle(Color.labCream.opacity(0.5))
        }
    }

    private func row(_ title: String, _ note: String, on: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack {
                named(title, note)
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(Color.labRed) }
            }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// How long the phone's free space lasts at this rate.
    private var room: String {
        let free = (try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        guard free > 0 else { return "" }
        return " " + String(localized: "手机剩下的空间还能录 \(Int(Double(free) / (Double(now.bitRate) * 60 / 8))) 分钟。")
    }

    static func rateNote(_ r: Int) -> String {
        switch r {
        case 24: String(localized: "电影的帧率，动作有拖影")
        case 25: String(localized: "欧洲 / 中国电视的帧率")
        case 30: String(localized: "日常，和原相机一样")
        default: String(localized: "动作流畅，可以做慢放；暗处噪点多")
        }
    }

    static func stabilizationNote(_ s: VideoSettings.Stabilization) -> String {
        switch s {
        case .off: String(localized: "画面最大，手持会抖")
        case .standard: String(localized: "画面略裁切，走路拍也稳")
        case .cinematic: String(localized: "裁切更多，最稳，取景器有一点延迟")
        }
    }

    static func codecNote(_ c: VideoSettings.Codec) -> String {
        switch c {
        case .hevc: String(localized: "推荐，文件最小")
        case .h264: String(localized: "老设备和网页都能播")
        case .proxy: String(localized: "剪辑用，ProRes 里最小")
        case .lt: String(localized: "剪辑用，画质和大小折中")
        case .prores: String(localized: "剪辑用，画质好，文件很大")
        case .hq: String(localized: "剪辑用，画质最好，文件最大")
        }
    }

    static func spaceNote(_ s: VideoSettings.Space) -> String {
        switch s {
        case .rec709: String(localized: "到处都能正常显示")
        case .p3: String(localized: "颜色更浓的部分也留住，苹果设备上最准")
        case .hlg: String(localized: "高光更亮，要 HDR 屏幕")
        case .log: String(localized: "画面发灰，留给后期调色，宽容度最大")
        case .log2: String(localized: "同 Apple Log，颜色范围更广")
        }
    }

    static func perMinute(_ bitRate: Int) -> String {
        let mb = Double(bitRate) * 60 / 8 / 1_000_000
        return mb >= 1000 ? String(format: "%.1f GB", mb / 1000) : String(format: "%.0f MB", mb)
    }
}
