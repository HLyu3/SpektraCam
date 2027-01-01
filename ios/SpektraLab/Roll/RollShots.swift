//  RollShots.swift — the pictures on the film while it is in the camera: the originals lie in `<library>/roll/` from the moment
//  they are taken, on no page of the app. Out of the camera the roll waits to be developed (`FilmRoll`), and each picture comes
//  onto the wall when it is printed.

import UIKit
import UniformTypeIdentifiers

extension ViewModel {
    private var rollFolder: URL { libraryRoot.appending(path: "roll", directoryHint: .isDirectory) }
    private var rollList: URL { rollFolder.appending(path: "shots.json") }

    /// What is on the film now, in the order it was taken.
    var rollShots: [RollShot] {
        guard let data = try? Data(contentsOf: rollList) else { return [] }
        do { return try JSONDecoder().decode([RollShot].self, from: data) } catch {
            rollList.keepAside()
            return []
        }
    }

    func keepOnRoll(_ shot: CameraController.Shot, film: String, frame: Int, ev: Double, size: (width: Double, height: Double)) async throws {
        let folder = rollFolder, file = UUID().uuidString + (shot.isRAW ? ".dng" : ".heic")
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try shot.data.write(to: folder.appending(path: file), options: .atomic)
        }.value
        store(rollShots + [RollShot(file: file, isRAW: shot.isRAW, film: film, frame: frame, ev: ev, width: size.width, height: size.height)], at: rollList)
        readRoll()
    }

    /// The back opened on the film: the last four turns on the spool are in the light.
    func fogRoll() {
        var shots = rollShots
        guard !shots.isEmpty else { return }
        for (k, i) in shots.indices.reversed().prefix(4).enumerated() { shots[i].fog = max(shots[i].fog ?? 0, 4 - k) }
        store(shots, at: rollList)
    }

    // MARK: rolls that are out

    private var rollsList: URL { rollFolder.appending(path: "rolls.json") }

    /// The camera is empty: what was on its film is a roll of its own now, to be developed.
    @discardableResult
    func takeRollOut() -> FilmRoll? {
        let shots = rollShots, state = RollState.saved()
        guard let film = shots.first?.film else { readRoll(); return nil }
        // The files stay where they are. On the new list first, then off the camera's: broken off in between, they are on both.
        let new = shots.filter { s in !capture.rolls.contains { $0.shots.contains { $0.file == s.file } } }
        var roll: FilmRoll?
        if !new.isEmpty {
            roll = FilmRoll(film: film, length: max(state.length, shots.count), shots: new)
            capture.rolls.append(roll!)
            saveRolls()
        }
        store([RollShot](), at: rollList)
        readRoll()
        return roll
    }

    func saveRolls() { store(capture.rolls, at: rollsList) }

    /// Changes one roll and keeps it.
    func change(_ id: UUID, _ how: (inout FilmRoll) -> Void) {
        guard let i = capture.rolls.firstIndex(where: { $0.id == id }) else { return }
        how(&capture.rolls[i]); saveRolls()
    }

    /// Every picture printed, or the rest not wanted: the negatives go.
    func putAway(_ id: UUID) {
        guard let i = capture.rolls.firstIndex(where: { $0.id == id }) else { return }
        let gone = capture.rolls.remove(at: i)
        saveRolls()
        for s in gone.shots { for url in [rollFolder.appending(path: s.file), negativeURL(s)] { try? FileManager.default.removeItem(at: url) } }
    }

    private func negativeURL(_ s: RollShot) -> URL { rollFolder.appending(path: s.file + "-neg.jpg") }

    /// One that was looked at before.
    func keptNegative(_ s: RollShot) -> UIImage? { UIImage(contentsOfFile: negativeURL(s).path) }

    func isSlide(_ roll: FilmRoll) -> Bool { FilmProcess(catalog.stock(roll.film)) == .e6 }

    func look(of shot: RollShot, in roll: FilmRoll, paper: String? = nil, mark: Int = 0) -> PhotoRecipe {
        roll.look(of: shot, on: rollRecipe(roll.film) ?? .standard, slide: isSlide(roll), paper: paper, mark: mark)
    }

    /// The film camera's frame in the phone's picture.
    private func frame(of shot: RollShot, on p: inout LibraryPhoto) {
        let upright = p.sourceAspect < 1
        p.crop = FrameCrop(width: upright ? shot.height : shot.width, height: upright ? shot.width : shot.height, aspect: .r3x2, portrait: upright)
        p.frameNumber = shot.frame
    }

    /// The picture as that look gives it, `longEdge` long, without putting it in the library.
    func picture(of shot: RollShot, _ look: PhotoRecipe, longEdge: Int) async throws -> UIImage {
        let file = rollFolder.appending(path: shot.file)
        let size = await Task.detached { (try? Data(contentsOf: file, options: .mappedIfSafe)).flatMap { ExportWriter.pixelSize(of: $0) } }.value ?? (4032, 3024)
        var p = LibraryPhoto(id: UUID(), name: "", fileName: "roll/" + shot.file, typeIdentifier: shot.isRAW ? "com.adobe.raw-image" : UTType.heic.identifier,
                             pixelWidth: size.0, pixelHeight: size.1, sourceAspect: Double(size.0) / Double(max(size.1, 1)), createdAt: Date(), recipe: look, isEdited: false, thumbnail: UIImage())
        frame(of: shot, on: &p)
        return try await renderThumbnail(for: p, recipe: look, longEdge: longEdge)
    }

    /// The film itself, held against the light: orange and turned about, grey, or a slide as it is. Lying as it does on the strip.
    func negative(of shot: RollShot, in roll: FilmRoll) async -> UIImage? {
        if let kept = keptNegative(shot) { return kept }
        var look = look(of: shot, in: roll)
        look.params[FilmParam.scanFilm.key] = 1
        guard let made = try? await picture(of: shot, look, longEdge: 900) else { return nil }
        let small = await Task.detached { () -> UIImage in
            let w: CGFloat = 600, upright = made.size.width < made.size.height
            let size = CGSize(width: w, height: (w * min(made.size.width, made.size.height) / max(made.size.width, made.size.height, 1)).rounded())
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
            return UIGraphicsImageRenderer(size: size, format: format).image { c in
                if upright { c.cgContext.translateBy(x: 0, y: size.height); c.cgContext.rotate(by: -.pi / 2); made.draw(in: CGRect(x: 0, y: 0, width: size.height, height: size.width)) }
                else { made.draw(in: CGRect(origin: .zero, size: size)) }
            }
        }.value
        if roll.developed { try? small.jpegData(compressionQuality: 0.85)?.write(to: negativeURL(shot), options: .atomic) }
        return small
    }

    /// One picture onto the wall as an ordinary photo. False: it could not be, and stays on its film.
    func keepPrint(of shot: RollShot, in roll: FilmRoll, _ look: PhotoRecipe) async -> Bool {
        let file = rollFolder.appending(path: shot.file)
        guard let data = await Task.detached(operation: { try? Data(contentsOf: file) }).value else { return false }
        var id: UUID?
        let added = await addCapturedShot(data, isRAW: shot.isRAW, look: look, develop: true, frame: shot.frame, file: file, own: { p in
            frame(of: shot, on: &p); id = p.id
        })
        guard added != nil else { return false }
        change(roll.id) { r in if let i = r.shots.firstIndex(where: { $0.file == shot.file }) { r.shots[i].printed = id } }
        return true
    }

    /// 冲印店: developed as the film asks for it, and every picture not printed yet onto the wall. Returns how many came.
    @discardableResult
    func lab(_ id: UUID, paper: String? = nil, mark: Int = 0) async -> Int {
        while capture.atLab != nil { try? await Task.sleep(for: .seconds(0.5)) }              // one roll after another
        guard let roll = capture.rolls.first(where: { $0.id == id }) else { return 0 }
        capture.atLab = id
        defer { capture.atLab = nil }
        if !roll.developed { change(id) { $0.push = 0; $0.tank = nil } }
        var came = 0
        for shot in roll.left {
            guard let now = capture.rolls.first(where: { $0.id == id }) else { break }
            if await keepPrint(of: shot, in: now, look(of: shot, in: now, paper: paper, mark: mark)) { came += 1 }
        }
        if capture.rolls.first(where: { $0.id == id })?.left.isEmpty == true { putAway(id) }
        return came
    }

    // MARK: for the wall

    /// What lies on the roll in the camera.
    func readRoll() {
        let state = RollState.saved(), shots = rollShots
        capture.roll = state.cassette ? shots.last.map { ($0.film, shots.count, max(state.length, shots.count), state.rewound || shots.count >= state.length) } : nil
    }

    /// At launch: the rolls waiting to be developed or printed, and one that was taken out as the app was quit.
    func resumeRoll() {
        guard Older.hasFilmCamera else { return }       // a library from a newer system keeps its rolls for the way back
        if let data = try? Data(contentsOf: rollsList) {
            do { capture.rolls = try JSONDecoder().decode([FilmRoll].self, from: data) } catch { rollsList.keepAside() }
        }
        if !RollState.saved().cassette { takeRollOut() }
        readRoll()
        for r in capture.rolls where r.left.isEmpty { putAway(r.id) }
    }
}

extension FilmRoll {
    /// What the lab does with it once it is developed.
    func restWord(slide: Bool) -> String {
        let n = left.count
        return slide ? String(localized: "其余的都收进底片页") : n == shots.count ? String(localized: "\(n) 张一起印") : String(localized: "其余 \(n) 张一起印")
    }
}
