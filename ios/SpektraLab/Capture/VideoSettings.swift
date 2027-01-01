//  VideoSettings.swift — 视频模式's choices (实验性功能), kept in UserDefaults: size, frame rate, stabilisation; the codec and
//  colour space of the finished file; with a film, whether it is developed after the shooting (拍完再冲) and what the original
//  is kept as until then.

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
        #if os(iOS)
        var mode: AVCaptureVideoStabilizationMode {
            switch self {
            case .off: .off
            case .standard: .standard
            case .cinematic: .cinematicExtended
            }
        }
        #endif
    }
    enum Codec: String, CaseIterable, Sendable {
        case hevc, h264, proxy = "prores_proxy", lt = "prores_lt", prores = "prores_422", hq = "prores_hq"
        var title: String {
            switch self {
            case .hevc: "HEVC"
            case .h264: "H.264"
            case .proxy: "ProRes 422 Proxy"
            case .lt: "ProRes 422 LT"
            case .prores: "ProRes 422"
            case .hq: "ProRes 422 HQ"
            }
        }
        var type: AVVideoCodecType {
            switch self {
            case .hevc: .hevc
            case .h264: .h264
            case .proxy: .proRes422Proxy
            case .lt: .proRes422LT
            case .prores: .proRes422
            case .hq: .proRes422HQ
            }
        }
        var isProRes: Bool { self != .hevc && self != .h264 }
        /// H.264 is 8 bits here: too few steps for HLG or a log curve.
        func holds(_ s: Space) -> Bool { self != .h264 || !s.tenBit }

        /// Bits a pixel of a frame. ProRes's are Apple's target rates; `dense`: a log original, or a print with its grain.
        func bits(dense: Bool) -> Double {
            switch self {
            case .hevc: dense ? 0.4 : 0.16
            case .h264: dense ? 0.6 : 0.24
            case .proxy: 0.72
            case .lt: 1.64
            case .prores: 2.37
            case .hq: 3.54
            }
        }
    }
    enum Space: String, CaseIterable, Sendable {
        case rec709 = "709", p3, hlg, log, log2
        var title: String {
            switch self {
            case .rec709: "Rec. 709"
            case .p3: "P3 D65"
            case .hlg: "HDR · HLG"
            case .log: "Apple Log"
            case .log2: "Apple Log 2"
            }
        }
        var isLog: Bool { self == .log || self == .log2 }
        var tenBit: Bool { isLog || self == .hlg }
        #if os(iOS)
        var capture: AVCaptureColorSpace? {
            switch self {
            case .rec709: return .sRGB
            case .p3: if #available(iOS 18.0, *) { return .P3_D65 } else { return nil }         // its file says sRGB's curve (`ClipPixels`)
            case .hlg: return .HLG_BT2020
            case .log: if #available(iOS 17.2, *) { return .appleLog } else { return nil }
            case .log2: if #available(iOS 26.0, *) { return .appleLog2 } else { return nil }
            }
        }
        #endif
    }
    /// What the recorder does: the camera's own picture; the film's colours at once; the original, developed afterwards.
    enum Take: Sendable { case plain, live, later }

    static let rates = [24, 25, 30, 60]

    var size: Size = .uhd
    var fps = 30
    var stabilization: Stabilization = .standard
    /// The finished file's: the camera's own picture without a film, the film's print with one.
    var codec: Codec = .hevc
    var space: Space = .rec709
    /// 拍完再冲, and what the original is kept as.
    var later = true
    var negativeCodec: Codec = .hevc
    var negativeSpace: Space = .log
    /// A roll is loaded and shown.
    var film = false

    var take: Take { !film ? .plain : later ? .later : .live }
    /// A film's print is an ordinary picture: Rec. 709 or P3.
    var printSpace: Space { space == .p3 ? .p3 : .rec709 }
    /// What the camera hands over: the film's colours at once were measured on ordinary video.
    var captured: Space { take == .later ? negativeSpace : take == .live ? .rec709 : space }
    /// What is written while recording.
    var file: (codec: Codec, space: Space) {
        let (c, s) = take == .later ? (negativeCodec, negativeSpace) : (codec, take == .live ? printSpace : space)
        return (c.holds(s) ? c : .hevc, s)
    }

    /// "4K · 30" for the format chip.
    var label: String { "\(size.title) · \(fps)" }

    static func bitRate(_ codec: Codec, size: Size, fps: Int, dense: Bool) -> Int {
        Int(Double(size.dimensions.width) * Double(size.dimensions.height) * Double(fps) * codec.bits(dense: dense))
    }
    /// Of the file written while recording.
    var bitRate: Int { Self.bitRate(file.codec, size: size, fps: fps, dense: file.space.isLog) }
    /// Of the film's print made afterwards.
    var printBitRate: Int { Self.bitRate(codec, size: size, fps: fps, dense: true) }

    /// As this lens can record it: what it lacks, by the nearest it has. The choice itself stays, for the next lens.
    func fitted(to o: Offer) -> VideoSettings {
        var v = self
        let rates = size == .uhd ? o.rates4K : o.rates1080
        if !rates.isEmpty, !rates.contains(fps) { v.fps = rates.contains(30) ? 30 : rates.last! }
        if !o.spaces.contains(space) { v.space = .rec709 }
        if !o.log.contains(negativeSpace) {
            if let other = o.log.first { v.negativeSpace = other } else { v.later = false }
        }
        if !o.codecs.contains(codec) || !codec.holds(v.take == .plain ? v.space : v.printSpace) { v.codec = .hevc }
        if !o.codecs.contains(negativeCodec) || negativeCodec == .h264 { v.negativeCodec = .hevc }
        return v
    }

    static func saved(_ d: UserDefaults = .standard) -> VideoSettings {
        func kept<T: RawRepresentable>(_ key: String, _ other: T) -> T where T.RawValue == String { d.string(forKey: key).flatMap(T.init) ?? other }
        var v = VideoSettings()
        v.size = kept(sizeKey, v.size); v.fps = d.object(forKey: fpsKey) as? Int ?? v.fps
        v.stabilization = kept(stabilizationKey, v.stabilization)
        v.codec = kept(codecKey, v.codec); v.space = kept(spaceKey, v.space)
        v.later = d.object(forKey: laterKey) as? Bool ?? v.later
        v.negativeCodec = kept(negativeCodecKey, v.negativeCodec); v.negativeSpace = kept(negativeSpaceKey, v.negativeSpace)
        return v
    }

    func save(_ d: UserDefaults = .standard) {
        for (key, value) in [(Self.sizeKey, size.rawValue), (Self.stabilizationKey, stabilization.rawValue), (Self.codecKey, codec.rawValue), (Self.spaceKey, space.rawValue),
                             (Self.negativeCodecKey, negativeCodec.rawValue), (Self.negativeSpaceKey, negativeSpace.rawValue)] { d.set(value, forKey: key) }
        d.set(fps, forKey: Self.fpsKey)
        d.set(later, forKey: Self.laterKey)
    }

    static let sizeKey = "SpektraLab.videoSize", fpsKey = "SpektraLab.videoFPS"
    static let stabilizationKey = "SpektraLab.videoStabilization", codecKey = "SpektraLab.videoCodec"
    static let spaceKey = "SpektraLab.videoSpace", laterKey = "SpektraLab.videoLater"
    static let negativeCodecKey = "SpektraLab.videoNegativeCodec", negativeSpaceKey = "SpektraLab.videoNegativeSpace"

    /// What this lens can record, as the page shows it.
    struct Offer: Sendable, Equatable {
        var rates4K: [Int] = [], rates1080: [Int] = []
        /// At the size and rate asked for.
        var spaces: [Space] = [.rec709]
        var proRes = false
        var codecs: [Codec] { Codec.allCases.filter { proRes || !$0.isProRes } }
        var log: [Space] { spaces.filter(\.isLog) }
    }
}

#if os(iOS)
extension VideoSettings {
    /// The device format that records this: the size exactly, the rate inside its ranges, the colour space among its own; a full
    /// (not binned) read-out first, then the widest field of view, then for ProRes one with 4:2:2 colour. Nil when the lens has
    /// none (the rate falls back in the caller).
    static func format(on device: AVCaptureDevice, size: Size, fps: Int, space: Space = .rec709, proRes: Bool = false) -> AVCaptureDevice.Format? {
        guard let colour = space.capture else { return nil }
        let (w, h) = size.dimensions
        let fits = device.formats.filter { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return d.width == w && d.height == h && f.supportedColorSpaces.contains(colour)
                && f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate }
        }
        func rank(_ f: AVCaptureDevice.Format) -> (Int, Float, Int) {
            (f.isVideoBinned ? 1 : 0, -f.videoFieldOfView, isFullColour(f) == proRes ? 0 : 1)
        }
        return fits.min { rank($0) < rank($1) }
    }

    /// 4:2:2, 10 bits: only on phones that record ProRes.
    static func isFullColour(_ f: AVCaptureDevice.Format) -> Bool {
        CMFormatDescriptionGetMediaSubType(f.formatDescription) == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
    }

    static func offer(on device: AVCaptureDevice, size: Size, fps: Int) -> Offer {
        func has(_ s: Size) -> [Int] { rates.filter { format(on: device, size: s, fps: $0) != nil } }
        return Offer(rates4K: has(.uhd), rates1080: has(.hd),
                     spaces: Space.allCases.filter { format(on: device, size: size, fps: fps, space: $0) != nil },
                     proRes: device.formats.contains(where: isFullColour))
    }
}
#endif
