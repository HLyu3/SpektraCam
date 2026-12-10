//  UpdateCheck.swift — 有新版本时提醒: reads the public SideStore source (source.json in the GitHub repo) at most
//  every 12 hours and offers the newest version when it is newer than this build. Nothing about the user is sent;
//  it is one GET of a public file. Off with Settings › 关于 › 自动检查更新.

import Foundation
import UIKit

@MainActor
final class UpdateCheck: ObservableObject {
    static let shared = UpdateCheck()

    static let enabledKey = "SpektraLab.checkUpdates"
    private static let checkedKey = "SpektraLab.updateCheckedAt"
    private static let skippedKey = "SpektraLab.skippedVersion"
    private static let source = URL(string: "https://raw.githubusercontent.com/HLyu3/SpektraCam/main/source.json")!
    private static let interval: TimeInterval = 12 * 3600

    struct Release: Equatable {
        let version: String
        let notes: String
        var page: URL { URL(string: "https://github.com/HLyu3/SpektraCam/releases/tag/v\(version)")! }
    }

    /// A newer version, not skipped — what the library's banner shows.
    @Published private(set) var available: Release?
    /// The last answer, for Settings: the newest version found, or why there is none.
    @Published private(set) var status: String?
    @Published private(set) var checking = false

    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// `force` (Settings › 检查更新) ignores the 12-hour wait, the switch and a skipped version.
    func check(force: Bool = false) {
        let d = UserDefaults.standard
        guard !checking else { return }
        if !force {
            guard d.object(forKey: Self.enabledKey) as? Bool ?? true else { return }
            if let last = d.object(forKey: Self.checkedKey) as? Date, Date().timeIntervalSince(last) < Self.interval { return }
        }
        checking = true
        Task {
            defer { checking = false }
            do {
                var request = URLRequest(url: Self.source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
                request.setValue("SpektraCam", forHTTPHeaderField: "User-Agent")
                let (data, _) = try await URLSession.shared.data(for: request)
                guard let newest = Self.newest(data) else { status = String(localized: "没读到版本信息"); return }
                d.set(Date(), forKey: Self.checkedKey)
                if Self.isNewer(newest.version, than: Self.current) {
                    status = String(localized: "有新版本 \(newest.version)")
                    if force || d.string(forKey: Self.skippedKey) != newest.version { available = newest }
                } else {
                    status = String(localized: "已是最新版本")
                    available = nil
                }
            } catch {
                NSLog("SpektraLab update check failed: %@", "\(error)")
                status = String(localized: "检查失败，请稍后再试")
            }
        }
    }

    func skip() {
        if let v = available?.version { UserDefaults.standard.set(v, forKey: Self.skippedKey) }
        available = nil
    }

    /// SideStore if it is installed (updating there keeps the app signed), else the release page.
    func openSideStore() {
        let page = available?.page
        UIApplication.shared.open(URL(string: "sidestore://")!) { ok in
            if !ok, let page { UIApplication.shared.open(page) }
        }
    }

    func openPage() { if let p = available?.page { UIApplication.shared.open(p) } }

    // MARK: parsing

    /// The first `versions` entry of the first app; its note in the phone's language (zh line, then en line).
    nonisolated static func newest(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let app = (json["apps"] as? [[String: Any]])?.first,
              let v = (app["versions"] as? [[String: Any]])?.first,
              let version = v["version"] as? String else { return nil }
        let lines = (v["localizedDescription"] as? String ?? "").components(separatedBy: "\n")
        let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
        let notes = (chinese ? lines.first : lines.dropFirst().first ?? lines.first) ?? ""
        return Release(version: version, notes: notes)
    }

    /// "2.1.10" > "2.1.9": compared number by number.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }
}
