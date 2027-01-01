//  GPUWork.swift — work on the GPU, and the app leaving the screen. iOS refuses GPU work from the background: a render,
//  a decode or an encode under way as the app is left fails, or comes out black without a word (an export broke off, the
//  rest of a batch failed one after another, shots stayed undeveloped).

import UIKit

enum GPUWork {
    private static let gate = NSCondition()
    nonisolated(unsafe) private static var away = false, times = 0

    /// From the app's start on: when it leaves the screen, and when it is back.
    @MainActor static func watch() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in set(away: true) }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in set(away: false) }
    }

    private static func set(away now: Bool) {
        gate.withLock {
            away = now
            if now { times += 1 }
            gate.broadcast()
        }
    }

    /// How often the app was left so far.
    static var leavings: Int { gate.withLock { times } }

    /// `work` with the app on screen: it waits for the app to come back, and is done again when the app was left meanwhile,
    /// however it ended. On the main thread, which is what brings the app back, it runs at once.
    static func run<T, E: Error>(_ work: () throws(E) -> T) throws(E) -> T {
        guard !Thread.isMainThread else { return try work() }
        while true {
            let before = gate.withLock { () -> Int in
                while away { gate.wait() }
                return times
            }
            let result: Result<T, E>
            do throws(E) { result = .success(try work()) } catch { result = .failure(error) }
            if before == gate.withLock({ times }) { return try result.get() }
            NSLog("SpektraLab GPU: the app was left meanwhile, once more")
        }
    }
}
