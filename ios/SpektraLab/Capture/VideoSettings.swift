//  VideoSettings.swift — 视频模式's choices (实验性功能): size, frame rate, stabilisation and codec, kept in UserDefaults.

import AVFoundation

struct VideoSettings: Sendable, Equatable {
    enum Size: String, CaseIterable, Sendable {
        case hd = "1080", uhd = "4k"
        var title: String { self == .uhd ? "4K" : "1080p" }
        var dimensions: (width: Int32, height: Int32) { self == .uhd ? (3840, 2160) : (1920, 1080) }
    }
    enum Stabilization: String, CaseIterable, Sendable {
        case off, standard, cinematic
        var title: String {
            switch self {
            case .off: String(localized: "关")
            case .standard: String(localized: "标准")
            case .cinematic: String(localized: "电影级")
            }
        }
        var mode: AVCaptureVideoStabilizationMode {
            switch self {
            case .off: .off
            case .standard: .standard
            case .cinematic: .cinematicExtended
            }
        }
    }
    enum Codec: String, CaseIterable, Sendable {
        case hevc, h264
        var title: String { self == .hevc ? "HEVC" : "H.264" }
        var type: AVVideoCodecType { self == .hevc ? .hevc : .h264 }
    }

    static let rates = [24, 25, 30, 60]

    var size: Size = .uhd
    var fps = 30
    var stabilization: Stabilization = .standard
    var codec: Codec = .hevc

    /// "4K · 30" for the format chip.
    var label: String { "\(size.title) · \(fps)" }

    /// Average bits a second, as Camera's: 4K30 HEVC ~ 40 Mb/s; H.264 takes about half again.
    var bitRate: Int {
        let pixels = Double(size.dimensions.width) * Double(size.dimensions.height)
        let perPixelFrame = codec == .hevc ? 0.16 : 0.24
        return Int(pixels * Double(fps) * perPixelFrame)
    }

    // UserDefaults keys (the page's @AppStorage uses the same).
    static let sizeKey = "SpektraLab.videoSize", fpsKey = "SpektraLab.videoFPS"
    static let stabilizationKey = "SpektraLab.videoStabilization", codecKey = "SpektraLab.videoCodec"

    init() {}
    init(size: String, fps: Int, stabilization: String, codec: String) {
        self.size = Size(rawValue: size) ?? .uhd
        self.fps = Self.rates.contains(fps) ? fps : 30
        self.stabilization = Stabilization(rawValue: stabilization) ?? .standard
        self.codec = Codec(rawValue: codec) ?? .hevc
    }

    /// The device format that records this: the size exactly, the rate inside its ranges; a full (not binned) read-out
    /// first, then the one with the widest field of view. Nil when the lens has none (the rate falls back in the caller).
    static func format(on device: AVCaptureDevice, size: Size, fps: Int) -> AVCaptureDevice.Format? {
        let (w, h) = size.dimensions
        let fits = device.formats.filter { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return d.width == w && d.height == h
                && f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate }
        }
        return fits.min { a, b in
            (a.isVideoBinned ? 1 : 0, -a.videoFieldOfView) < (b.isVideoBinned ? 1 : 0, -b.videoFieldOfView)
        }
    }

    /// The rates this lens records at this size.
    static func rates(on device: AVCaptureDevice, size: Size) -> [Int] {
        rates.filter { format(on: device, size: size, fps: $0) != nil }
    }
}

import SwiftUI

/// 视频格式: size, frame rate, stabilisation, codec — what this lens offers, each with what it is for.
struct VideoSheet: View {
    @Binding var size: String
    @Binding var fps: Int
    @Binding var stabilization: String
    @Binding var codec: String
    let rates4K: [Int]
    let rates1080: [Int]
    /// A roll is loaded with 胶片预览 on: the video takes its colours.
    let film: Bool

    private var settings: VideoSettings { VideoSettings(size: size, fps: fps, stabilization: stabilization, codec: codec) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(VideoSettings.Size.allCases, id: \.self) { s in
                        let rates = s == .uhd ? rates4K : rates1080
                        if !rates.isEmpty || (rates4K.isEmpty && rates1080.isEmpty) {
                            row(s.title, s == .uhd ? String(localized: "细节最多，文件大") : String(localized: "文件小，最稳当"),
                                on: settings.size == s) { size = s.rawValue }
                        }
                    }
                } header: { Text(String(localized: "分辨率")) }
                Section {
                    let rates = settings.size == .uhd ? rates4K : rates1080
                    ForEach(rates.isEmpty ? VideoSettings.rates : rates, id: \.self) { r in
                        row("\(r) fps", Self.rateNote(r), on: settings.fps == r) { fps = r }
                    }
                } header: { Text(String(localized: "帧率")) }
                Section {
                    ForEach(VideoSettings.Stabilization.allCases, id: \.self) { s in
                        row(s.title, Self.stabilizationNote(s), on: settings.stabilization == s) { stabilization = s.rawValue }
                    }
                } header: { Text(String(localized: "防抖")) }
                Section {
                    ForEach(VideoSettings.Codec.allCases, id: \.self) { c in
                        row(c.title, c == .hevc ? String(localized: "推荐 · 文件小一半") : String(localized: "老设备和网页都能播"),
                            on: settings.codec == c) { codec = c.rawValue }
                    }
                } header: { Text(String(localized: "编码")) } footer: {
                    Text(String(localized: "约 \(Self.perMinute(settings.bitRate)) 一分钟。") + " "
                         + (film ? String(localized: "视频带这卷胶片的颜色和曝光，没有颗粒和光晕。")
                                 : String(localized: "没装胶卷（或开着实景预览）：录的是相机原本的画面。")))
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(String(localized: "视频格式"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ title: String, _ note: String, on: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.labCream)
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(Color.labRed) }
            }
        }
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

    static func perMinute(_ bitRate: Int) -> String {
        let mb = Double(bitRate) * 60 / 8 / 1_000_000
        return mb >= 1000 ? String(format: "%.1f GB", mb / 1000) : String(format: "%.0f MB", mb)
    }
}
