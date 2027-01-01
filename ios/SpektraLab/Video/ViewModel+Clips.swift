//  ViewModel+Clips.swift — 拍完再冲: the originals of videos shot on film, their list, and developing them one after another.
//  They lie beside the library, not in it (`<library>-video/`): gigabytes, which the library's backup would take along.

import AVFoundation
import UIKit

struct ClipProgress: Equatable { var done = 0, of = 0; var left: TimeInterval?; var waiting = false }

/// How long a frame takes, over the last sixty.
@MainActor private final class Pace {
    private var each: [TimeInterval] = [], last = Date()
    func restart() { last = Date() }
    func left(_ frames: Int) -> TimeInterval? {
        each.append(Date().timeIntervalSince(last)); last = Date()
        if each.count > 60 { each.removeFirst() }
        return each.count > 10 ? each.reduce(0, +) / Double(each.count) * Double(frames) : nil
    }
}

extension ViewModel {
    private var clipFolder: URL { URL(filePath: libraryRoot.path + "-video", directoryHint: .isDirectory) }
    private var clipList: URL { clipFolder.appending(path: "clips.json") }
    func originalURL(_ c: FilmClip) -> URL { clipFolder.appending(path: c.file) }
    func stillURL(_ c: FilmClip) -> URL { clipFolder.appending(path: c.id.uuidString + ".jpg") }
    private func piecesURL(_ c: FilmClip) -> URL { clipFolder.appending(path: c.id.uuidString, directoryHint: .isDirectory) }

    /// Some of it is developed already.
    func begun(_ c: FilmClip) -> Bool { FileManager.default.fileExists(atPath: piecesURL(c).appending(path: "0.mov").path) }

    /// Everything the videos take up, for Settings.
    var clipBytes: Int64 {
        let all = FileManager.default.enumerator(at: clipFolder, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? []
        return all.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    func loadClips() {
        guard let data = try? Data(contentsOf: clipList) else { return }
        guard let clips = try? JSONDecoder().decode([FilmClip].self, from: data) else { clipList.keepAside(); return }
        capture.clips = clips
        // The app was ended while it recorded: the file is good up to its last ten seconds.
        // shortcut: exposed as at its start all along, note the exposures on disk while recording if this ever matters.
        for c in clips where c.seconds == 0 {
            Task {
                let seconds = try? await AVURLAsset(url: originalURL(c)).load(.duration).seconds
                if let seconds, seconds > 0 { change(c.id) { $0.seconds = seconds } } else { removeClip(c.id) }
            }
        }
        // An original goes once its print has been in Photos for as long as negatives are kept.
        let days = Self.negativeKeepDays
        for c in clips { if days > 0, let printed = c.printed, printed < Date().addingTimeInterval(-Double(days) * 86_400) { removeClip(c.id) } }
    }

    func change(_ id: UUID, _ how: (inout FilmClip) -> Void) {
        guard let i = capture.clips.firstIndex(where: { $0.id == id }) else { return }
        how(&capture.clips[i])
        store(capture.clips, at: clipList)
    }

    /// A recording begins. On the list from now on, so that it is found again should the app be ended.
    func newClip(_ look: PhotoRecipe, _ v: VideoSettings, turn: Double, ev: Double) -> (id: UUID, url: URL)? {
        try? FileManager.default.createDirectory(at: clipFolder, withIntermediateDirectories: true)
        var values = URLResourceValues(), folder = clipFolder
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        let id = UUID()
        var c = FilmClip(id: id, file: id.uuidString + ".mov", look: look, negative: v.negativeSpace.rawValue, codec: v.codec.rawValue, space: v.printSpace.rawValue,
                         size: v.size.rawValue, fps: v.fps, turn: turn)
        c.note(ev, at: 0)
        capture.clips.insert(c, at: 0)
        guard store(capture.clips, at: clipList) else { capture.clips.removeFirst(); return nil }
        return (id, originalURL(c))
    }

    /// The recording is over: what was recorded, or nothing.
    func endClip(_ id: UUID, _ made: FilmVideoRecorder.Recorded?) {
        guard let made else { removeClip(id); return }
        change(id) { $0.seconds = made.seconds; if !made.exposures.isEmpty { $0.exposures = made.exposures } }
        Task { await makeStill(id) }
    }

    func removeClip(_ id: UUID) {
        guard let c = capture.clips.first(where: { $0.id == id }) else { return }
        pauseClip(id)
        capture.clips.removeAll { $0.id == id }
        store(capture.clips, at: clipList)
        for url in [originalURL(c), stillURL(c), piecesURL(c)] { try? FileManager.default.removeItem(at: url) }
    }

    private func maker(_ c: FilmClip) async throws -> ClipDeveloper {
        guard let engine else { throw EngineError.failed(status: -1, message: String(localized: "引擎没有启动")) }
        return try await ClipDeveloper(clip: c, original: originalURL(c), folder: piecesURL(c), filmName: filmName(for: c.look.filmStock), engine: engine)
    }

    /// Its middle frame developed, for the list.
    func makeStill(_ id: UUID) async {
        guard let c = capture.clips.first(where: { $0.id == id }), c.seconds > 0, !FileManager.default.fileExists(atPath: stillURL(c).path) else { return }
        guard let still = try? await maker(c).still() else { return }
        let upright = UIImage(cgImage: still, scale: 1, orientation: c.turn == 90 ? .right : c.turn == 180 ? .down : c.turn == 270 ? .left : .up)
        let small = 640 / max(upright.size.width, upright.size.height), size = CGSize(width: upright.size.width * small, height: upright.size.height * small)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        try? UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { _ in upright.draw(in: CGRect(origin: .zero, size: size)) }.write(to: stillURL(c))
        capture.clipStills[id] = UIImage(contentsOfFile: stillURL(c).path)
    }

    // MARK: developing

    func developClips(_ ids: [UUID]) {
        for id in ids where !capture.clipQueue.contains(id) {
            change(id) { $0.problem = nil; $0.printed = nil }
            capture.clipQueue.append(id)
        }
        guard capture.clipTask == nil else { return }
        capture.clipTask = Task { [weak self] in
            while let self, let id = self.capture.clipQueue.first, !Task.isCancelled {
                do { try await self.develop(id) } catch is CancellationError {} catch {
                    NSLog("SpektraLab video develop: %@", "\(error)")
                    self.change(id) { $0.problem = self.words(error) }
                }
                self.capture.clipProgress = nil
                self.capture.clipQueue.removeAll { $0 == id }
            }
            self?.capture.clipTask = nil
        }
    }

    /// Stops it; the pieces made so far stay. The others go on.
    func pauseClip(_ id: UUID) {
        guard capture.clipQueue.contains(id) else { return }
        guard capture.clipQueue.first == id, let running = capture.clipTask else { capture.clipQueue.removeAll { $0 == id }; return }
        let rest = Array(capture.clipQueue.dropFirst())
        running.cancel()
        capture.clipQueue = []
        Task { await running.value; if !rest.isEmpty { developClips(rest) } }
    }

    /// Photos first: a video gives way while one is open, exported or developed, while the camera runs, and when the phone is too hot.
    private var clipMayWork: Bool {
        engineIdle && !CameraController.shared.session.isRunning && ProcessInfo.processInfo.thermalState != .critical
            && UIApplication.shared.applicationState != .background
    }

    private func develop(_ id: UUID) async throws {
        guard let c = capture.clips.first(where: { $0.id == id }) else { return }
        capture.clipProgress = ClipProgress()
        let maker = try await maker(c), count = maker.times.count, began = Date()
        let have = (0..<maker.pieces).filter(maker.isMade).count
        // The print, and once more while it is put together.
        let size = VideoSettings.Size(rawValue: c.size) ?? .hd, codec = VideoSettings.Codec(rawValue: c.codec) ?? .hevc
        let needs = Double(VideoSettings.bitRate(codec, size: size, fps: c.fps, dense: true)) / 8 * c.seconds * (2 - Double(have) / Double(maker.pieces)) * 1.1
        let free = (try? clipFolder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard needs < Double(free) else { throw ClipDeveloper.Failure(String(localized: "手机空间不够，还差 \(ExportSheet.format(bytes: Int64(needs) - free))")) }

        let pace = Pace()
        capture.clipProgress = ClipProgress(done: min(have * FilmClip.piece, count), of: count)
        for piece in 0..<maker.pieces where !maker.isMade(piece) {
            var tries = 0
            pace.restart()
            while true {
                let left = GPUWork.leavings
                do {
                    try await maker.make(piece) {
                        try Task.checkCancellation()
                        while !self.clipMayWork {
                            if self.capture.clipProgress?.waiting == false { self.capture.clipProgress?.waiting = true }
                            try await Task.sleep(for: .milliseconds(300))
                            pace.restart()
                        }
                        if self.capture.clipProgress?.waiting == true { self.capture.clipProgress?.waiting = false }
                    } done: { done in
                        self.capture.clipProgress = ClipProgress(done: done, of: count, left: pace.left(count - done))
                    }
                    break
                } catch is CancellationError { throw CancellationError() } catch {
                    // iOS took the coder away as the app was left: this piece once more, now that it is back.
                    guard left != GPUWork.leavings, tries < 5 else { throw error }
                    tries += 1
                    while UIApplication.shared.applicationState == .background { try await Task.sleep(for: .milliseconds(300)) }
                }
            }
        }
        try Task.checkCancellation()
        let out = clipFolder.appending(path: id.uuidString + "-print.mov")
        defer { try? FileManager.default.removeItem(at: out) }
        try await maker.join(to: out)
        NSLog("SpektraLab video develop: %d frames of %dx%d in %.1f s, %@", count, maker.width, maker.height, Date().timeIntervalSince(began), c.codec)
        guard await FilmVideoRecorder.saveToPhotos(out, taken: c.taken) else {
            throw ClipDeveloper.Failure(String(localized: "没能存进“照片”，请检查权限和空间"))
        }
        maker.removePieces()
        change(id) { $0.printed = Date() }
        libraryMessage = String(localized: "视频冲好了，已存到“照片”")
    }
}
