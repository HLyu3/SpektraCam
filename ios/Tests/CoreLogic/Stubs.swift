//  Stubs.swift — what the pure model files reach outside themselves, standing in for the app on the Mac.
//  Only `SpektraEngine.defaultResources()` (StockCatalog's resource folder); point SPEKTRAFILM_ENGINE_RESOURCES at
//  the engine's resources to load the real catalogue.

import Foundation

enum SpektraEngine {
    static func defaultResources() -> URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["SPEKTRAFILM_ENGINE_RESOURCES"] ?? "/nonexistent")
    }
}
