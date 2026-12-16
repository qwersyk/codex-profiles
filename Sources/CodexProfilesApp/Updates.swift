import AppKit

struct AppRelease: Decodable {
    let tag_name: String
    let draft, prerelease: Bool
    let assets: [Asset]
    struct Asset: Decodable { let name: String }

    static let repository = "https://github.com/qwersyk/codex-profiles"
    static let endpoint = URL(string: "https://api.github.com/repos/qwersyk/codex-profiles/releases/latest")!
    private static let imageName = "Codex-Profiles-arm64.dmg"

    private static func components(_ value: String) -> [Int]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count else { return nil }
        return numbers.count == 2 ? numbers + [0] : numbers
    }

    func newerVersion(than installed: String) throws -> String? {
        let version = tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name
        guard !draft, !prerelease, let current = Self.components(installed),
              let latest = Self.components(version) else { throw URLError(.cannotParseResponse) }
        return current.lexicographicallyPrecedes(latest) ? version : nil
    }

    static func latest() async throws -> Self {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpShouldHandleCookies = false
        request.setValue("CodexProfiles", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 200 {
            return try JSONDecoder().decode(Self.self, from: data)
        }
        // Public API rate limits are shared by all clients on the same network.
        request.url = URL(string: repository + "/releases/latest")
        request.httpMethod = "HEAD"
        let (_, page) = try await URLSession.shared.data(for: request)
        guard (page as? HTTPURLResponse)?.statusCode == 200, let url = page.url,
              url.absoluteString == repository + "/releases/tag/" + url.lastPathComponent else {
            throw URLError(.badServerResponse)
        }
        return Self(tag_name: url.lastPathComponent, draft: false, prerelease: false, assets: [])
    }

    var download: URL? {
        #if arch(arm64)
        if assets.contains(where: { $0.name == Self.imageName }) {
            return URL(string: Self.repository + "/releases/download/" + tag_name + "/" + Self.imageName)
        }
        #endif
        return nil
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    @Published private(set) var checking = false
    private var timer: Task<Void, Never>?
    private let defaults = UserDefaults.standard

    func start() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                if NSApp.isActive { await self?.check(manual: false) }
                do { try await Task.sleep(nanoseconds: 3600_000_000_000) } catch { break }
            }
        }
    }

    func check(manual: Bool) async {
        guard !checking, let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        if !manual {
            guard defaults.object(forKey: "check_updates") as? Bool ?? true,
                  Date().timeIntervalSince1970 - defaults.double(forKey: "last_update_check") >= 86400 else { return }
        }
        checking = true
        defer { checking = false }
        let alert = NSAlert()
        alert.alertStyle = .informational
        do {
            let release = try await AppRelease.latest()
            let version = try release.newerVersion(than: installed)
            if !manual && (!NSApp.isActive || NSApp.keyWindow?.sheetParent != nil || NSApp.modalWindow != nil) { return }
            defaults.set(Date().timeIntervalSince1970, forKey: "last_update_check")
            guard let version else {
                if manual {
                    alert.messageText = "Codex Profiles is up to date"
                    alert.informativeText = "You’re running version \(installed)."
                    alert.runModal()
                }
                return
            }
            if !manual && defaults.string(forKey: "skipped_update") == version { return }
            alert.messageText = "Codex Profiles \(version) is available"
            alert.informativeText = release.download == nil
                ? "You’re using \(installed). Download the new version from GitHub."
                : "Open the downloaded disk image and drag Codex Profiles to Applications."
            alert.addButton(withTitle: release.download == nil ? "View Release" : "Download Update")
            alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: "Skip This Version")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                NSWorkspace.shared.open(release.download ?? URL(string: AppRelease.repository + "/releases/latest")!)
            case .alertThirdButtonReturn: defaults.set(version, forKey: "skipped_update")
            default: break
            }
        } catch {
            if manual {
                alert.messageText = "Couldn’t check for updates"
                alert.informativeText = "Try again later or check GitHub for the latest release."
                alert.addButton(withTitle: "OK")
                alert.addButton(withTitle: "View Releases")
                if alert.runModal() == .alertSecondButtonReturn {
                    NSWorkspace.shared.open(URL(string: AppRelease.repository + "/releases")!)
                }
            }
        }
    }
}
