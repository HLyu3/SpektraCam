//  SavedRecipe.swift — a named look the person keeps (配方), as stored in recipes.json.

import Foundation

struct SavedRecipe: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var recipe: PhotoRecipe
    var created = Date()

    var roll: String { "recipe:" + id.uuidString }
}
