//  ViewModel+EditHistory.swift — 编辑历史 (2026-12-06, after upstream 2.4.2's Edit History): every settled step of a
//  photo's look and crop, kept across opens in `<library>/history/<id>.json` (newest last, 200 at most). The editor's
//  undo / redo stay as they were (this session's steps); a history row goes back to any kept step, itself undoable.

import Foundation

/// One kept step: the look and crop as they settled, and when.
struct HistoryStep: Codable, Equatable, Identifiable {
    var at: Date
    var recipe: PhotoRecipe
    var crop: FrameCrop
    var id: Date { at }
}

/// A photo's history as kept: the steps and which one the photo is at. Steps after `current` are greyed in the sheet
/// and dropped by the next new edit (as Photoshop's History panel).
struct HistoryFile: Codable {
    var steps: [HistoryStep] = []
    var current: Int? = nil

    /// The index the photo is at (the last step when none was chosen).
    var at: Int { min(current ?? steps.count - 1, steps.count - 1) }
}

extension ViewModel {
    static let historyCap = 200

    func historyURL(for id: UUID) -> URL {
        libraryRoot.appendingPathComponent("history", isDirectory: true).appendingPathComponent(id.uuidString + ".json")
    }

    func editHistory(for id: UUID) -> HistoryFile {
        guard let data = try? Data(contentsOf: historyURL(for: id)) else { return HistoryFile() }
        if let file = try? JSONDecoder().decode(HistoryFile.self, from: data) { return file }
        // The first builds of 2026-12-06 kept a bare list.
        return HistoryFile(steps: (try? JSONDecoder().decode([HistoryStep].self, from: data)) ?? [])
    }

    private func saveHistory(_ file: HistoryFile, for id: UUID) {
        let url = historyURL(for: id)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(file) { try? data.write(to: url, options: .atomic) }
        historyVersion += 1
    }

    /// A new edit of the open photo becomes a step after the one it is at; greyed steps after that go.
    func recordHistoryStep(_ snapshot: EditSnapshot) {
        guard let id = editingPhotoID else { return }
        var file = editHistory(for: id)
        if !file.steps.isEmpty {
            let at = file.at
            if file.steps[at].recipe == snapshot.recipe && file.steps[at].crop == snapshot.crop { return }
            file.steps.removeSubrange((at + 1)...)
        }
        file.steps.append(HistoryStep(at: Date(), recipe: snapshot.recipe, crop: snapshot.crop))
        if file.steps.count > Self.historyCap { file.steps.removeFirst(file.steps.count - Self.historyCap) }
        file.current = nil
        saveHistory(file, for: id)
    }

    /// Back (or forward again) to a kept step; the steps after it stay, greyed, until a new edit.
    func goBack(to index: Int) {
        guard !exporting, let id = editingPhotoID else { return }
        var file = editHistory(for: id)
        guard file.steps.indices.contains(index) else { return }
        let step = file.steps[index]
        settleTask?.cancel()
        settle()
        file = editHistory(for: id)          // settle may have kept a step, and dropped the greyed ones (this one too)
        guard let place = file.steps.firstIndex(of: step) else { return }
        let target = EditSnapshot(recipe: step.recipe, crop: step.crop)
        if target != editSnapshot {
            undoStack.append(editSnapshot)
            redoStack = []
            restore(target)
        }
        file.current = place == file.steps.count - 1 ? nil : place
        saveHistory(file, for: id)
    }

    /// After an undo or redo: the history's place moves to the step that look is (nearest the current place).
    func followHistory(to snapshot: EditSnapshot) {
        guard let id = editingPhotoID else { return }
        var file = editHistory(for: id)
        let matches = file.steps.indices.filter { file.steps[$0].recipe == snapshot.recipe && file.steps[$0].crop == snapshot.crop }
        guard let near = matches.min(by: { abs($0 - file.at) < abs($1 - file.at) }) else { return }
        file.current = near == file.steps.count - 1 ? nil : near
        saveHistory(file, for: id)
    }

    /// What changed at a step, from the one before it, in words.
    func historyLine(_ step: HistoryStep, after previous: HistoryStep?) -> String {
        guard let previous else { return String(localized: "打开时：") + filmName(for: step.recipe.filmID) }
        var parts = RecipeGroup.changed(from: previous.recipe, to: step.recipe).map(\.title)
        if step.recipe.filmID != previous.recipe.filmID, !parts.isEmpty { parts[0] = String(localized: "换胶片：") + filmName(for: step.recipe.filmID) }
        if step.crop != previous.crop { parts.append(String(localized: "裁剪")) }
        return parts.isEmpty ? String(localized: "调整") : parts.joined(separator: " · ")
    }
}
