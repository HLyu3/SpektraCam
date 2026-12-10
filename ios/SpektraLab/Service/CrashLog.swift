//  CrashLog.swift — a note of why the last run died, shown at the next launch.
//
//  A crash runs no Swift code after it, so the note is left by handlers installed at launch: one for Objective-C
//  exceptions, one for each fatal signal. The signal handler only calls open / write / close (async-signal-safe)
//  on a path and texts made at install time, then hands the signal back so iOS still writes its own report.

import Foundation

enum CrashLog {
    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("last-crash.txt")
    /// Where builds before 2026-12-10 left the note.
    private static let legacyKey = "lastCrash"

    /// Call once, first thing at launch.
    static func install() {
        crashNotePath = strdup(file.path)
        for (signal, name) in [(SIGABRT, "SIGABRT"), (SIGSEGV, "SIGSEGV"), (SIGBUS, "SIGBUS"),
                               (SIGILL, "SIGILL"), (SIGFPE, "SIGFPE"), (SIGTRAP, "SIGTRAP")] {
            crashSignalNotes[Int(signal)] = strdup("signal \(signal) (\(name))")
            Darwin.signal(signal, crashSignalHandler)
        }
        NSSetUncaughtExceptionHandler(crashExceptionHandler)
    }

    /// The note the previous run left, once.
    static func take() -> String? {
        defer {
            try? FileManager.default.removeItem(at: file)
            UserDefaults.standard.removeObject(forKey: legacyKey)
        }
        if let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty { return text }
        return UserDefaults.standard.string(forKey: legacyKey)
    }

    /// Ordinary code (an exception handler, not a signal handler).
    fileprivate static func write(_ text: String) {
        try? text.write(to: file, atomically: false, encoding: .utf8)
    }
}

// The handlers must be plain C function pointers, so what they read is global and set up before they can run.
nonisolated(unsafe) private var crashNotePath: UnsafeMutablePointer<CChar>?
nonisolated(unsafe) private var crashSignalNotes = [UnsafeMutablePointer<CChar>?](repeating: nil, count: 32)

private func crashSignalHandler(_ signal: Int32) {
    if let path = crashNotePath, signal >= 0, signal < 32, let note = crashSignalNotes[Int(signal)] {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if fd >= 0 {
            _ = write(fd, note, strlen(note))
            close(fd)
        }
    }
    Darwin.signal(signal, SIG_DFL)
    raise(signal)
}

private func crashExceptionHandler(_ exception: NSException) {
    CrashLog.write("exception \(exception.name.rawValue) — \(exception.reason ?? "no reason")")
}
