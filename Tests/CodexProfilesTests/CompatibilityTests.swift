import Foundation
import AppKit
@testable import RelayCore

@MainActor
enum CompatibilityTests {
    static func run() async throws {
        let suite = ProfileStoreTests()
        try suite.setUpWithError()
        defer { try? suite.tearDownWithError() }
        try discovery(suite)
        try recovery(suite)
        try identity()
        try await browserLogin(suite)
        try copySignInLink()
        try presentation()
        restartPreference()
        try SmartSwitchTests.run(in: suite.root)
        try await limits(suite)
    }

    private static func discovery(_ suite: ProfileStoreTests) throws {
        let files = FileManager.default
        let desktop = suite.root.appendingPathComponent("Relocated ChatGPT.app")
        let resources = desktop.appendingPathComponent("Contents/Resources")
        func install(_ url: URL) throws -> URL {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            return url
        }
        let override = suite.root.appendingPathComponent("override")
        let resolver = CodexCLI(desktopURL: desktop, environment: ["CODEX_PROFILES_CLI": override.path],
                                home: suite.home, applications: [], systemBins: [])
        XCTAssertEqual(resolver.executable, nil)
        let standalone = try install(suite.home.appendingPathComponent(".local/bin/codex"))
        XCTAssertEqual(resolver.executable?.path, standalone.path)
        let legacy = try install(resources.appendingPathComponent("codex"))
        XCTAssertEqual(resolver.executable?.path, legacy.path)
        let nested = try install(resources.appendingPathComponent("codex-cli/CodexCLI.app/Contents/MacOS/codex"))
        XCTAssertEqual(resolver.executable?.path, nested.path)
        let manifest = resources.appendingPathComponent("codex-cli/codex-package.json")
        try Data(#"{"version":"0.178.0-alpha.5"}"#.utf8).write(to: manifest)
        XCTAssertEqual(resolver.version, "0.178.0-alpha.5")
        let launcher = try install(resources.appendingPathComponent("codex-cli/bin/codex"))
        XCTAssertEqual(resolver.executable?.path, launcher.path)
        XCTAssertEqual(resolver.version, "0.178.0-alpha.5")
        XCTAssertEqual(resolver.runtimePaths.contains(resources.path + "/codex-cli/bin/../CodexCLI.app/Contents/MacOS/codex"), true)
        _ = try install(override)
        XCTAssertEqual(resolver.executable?.path, override.path)
        try files.removeItem(at: override)
        try files.createDirectory(at: override, withIntermediateDirectories: false)
        XCTAssertEqual(resolver.executable?.path, launcher.path)
        let clean = SessionRenewal.isolatedEnvironment(home: suite.home, base: [
            "CODEX_HOME": "wrong", "CODEX_CLI_PATH": "other", "CODEX_APP_SERVER_WS_URL": "other",
            "CODEX_API_KEY": "fixture", "CODEX_ACCESS_TOKEN": "fixture", "OPENAI_API_KEY": "fixture", "LANG": "en"
        ])
        XCTAssertEqual(clean, ["CODEX_HOME": suite.home.path, "CODEX_SQLITE_HOME": suite.home.path, "LANG": "en"])
        print("PASS: relocated, bundled, standalone and override CLI discovery and isolated login")
    }

    private static func recovery(_ suite: ProfileStoreTests) throws {
        let now = Date()
        let old = try SessionRenewalTests.auth("recovery", expires: now.addingTimeInterval(-3600))
        let profile = try suite.store.importAuthFile(from: suite.file(old), fallbackIndex: 1)
        let legacy = "Session renewal could not finish. Check that ChatGPT is installed and try again."
        try suite.store.recordRenewal(id: profile.id, status: legacy, now: now, failed: true)
        XCTAssertEqual(suite.store.nextRenewalID(now: now), profile.id)
        try suite.store.recordRenewal(id: profile.id, status: legacy, now: now, failed: true, requiresSignIn: true)
        XCTAssertEqual(suite.store.nextRenewalID(now: now.addingTimeInterval(90_000)), nil)
        try suite.store.recordRenewal(id: profile.id, status: "Network error", now: now, failed: true)
        XCTAssertEqual(suite.store.nextRenewalID(now: now), nil)
        XCTAssertEqual(suite.store.nextRenewalID(now: now, rejectedAccess: [profile.id]), nil)
        let fresh = try SessionRenewalTests.auth("recovery", expires: now.addingTimeInterval(10 * 86_400), refresh: "updated")
        _ = try suite.store.importAuthFile(from: suite.file(fresh), fallbackIndex: 1)
        XCTAssertEqual(suite.store.nextRenewalID(now: now), nil)
        XCTAssertEqual(suite.store.nextRenewalID(now: now, rejectedAccess: [profile.id]), profile.id)
        try fresh.write(to: suite.home.appendingPathComponent("auth.json"))
        XCTAssertEqual(suite.store.nextRenewalID(now: now, rejectedAccess: [profile.id]), nil)
        let index = suite.root.appendingPathComponent("store/profiles.json")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: index.path)[.posixPermissions] as? Int, 0o600)
        print("PASS: recover 2.0 discovery failures while preserving revocation and normal retry limits")
    }

    private static func identity() throws {
        let claims: [String: Any] = ["https://api.openai.com/auth": ["chatgpt_user_id": "user-1"],
                                     "https://api.openai.com/profile": ["email": "user@example.com"]]
        let payload = try JSONSerialization.data(withJSONObject: claims).base64EncodedString()
        let profile = try AccountProfile(data: JSONSerialization.data(withJSONObject: ["tokens": [
            "account_id": "workspace", "access_token": "header." + payload + ".signature"
        ]]))
        var response: JSON = .object(["account": .object(["type": .string("chatgpt"), "email": .null]),
                                      "userId": .string("user-1"),
                                      "workspaceRouting": .object(["chatgptAccountId": .string("workspace")])])
        XCTAssertEqual(profile.matches(response), true)
        response["workspaceRouting"]["chatgptAccountId"] = .string("other")
        XCTAssertEqual(profile.matches(response), false)
        response["workspaceRouting"] = .null
        response["account"]["email"] = .string("USER@example.com")
        response["userId"] = .string("user-2")
        XCTAssertEqual(profile.matches(response), false)
        response["userId"] = .null
        XCTAssertEqual(profile.matches(response), true)
        print("PASS: live switch validates user and workspace and handles nullable runtime emails")
    }

    private static func browserLogin(_ suite: ProfileStoreTests) async throws {
        let cli = try SessionRenewalTests.script(suite, """
        [[ "$1" == login && "$CODEX_HOME" == "$HOME/.codex" && "$CODEX_SQLITE_HOME" == "$CODEX_HOME" ]] || exit 2
        print -r -- 'Open https://auth.openai.com/authorize?state=fixture' >&2
        print -r -- '{"tokens":{"account_id":"test","access_token":"fake"}}' > "$CODEX_HOME/auth.json"
        """)
        let (events, continuation) = AsyncStream<CodexLoginEvent>.makeStream()
        let controller = try CodexLoginController.start(codexCLIURL: cli) { event in
            continuation.yield(event)
            if case .finished = event { continuation.finish() }
        }
        let file = controller.authURL
        defer { controller.cleanup() }
        var ready = false, finished = false
        for await event in events {
            switch event {
            case .ready(let url): ready = url.absoluteString == "https://auth.openai.com/authorize?state=fixture"
            case .finished(let status, let cancelled): finished = status == 0 && !cancelled
            }
        }
        XCTAssertEqual(ready && finished, true)
        XCTAssertEqual(try AccountProfile(data: Data(contentsOf: file)).accountID, "test")
        controller.cleanup()
        XCTAssertEqual(FileManager.default.fileExists(atPath: file.path), false)
        print("PASS: simulated browser sign-in delivers the link, saves auth in isolation and removes scratch files")
    }

    private static func copySignInLink() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("unchanged", forType: .string)
        var state = BrowserLoginState()
        XCTAssertEqual(state.copyLink(to: board), false)
        XCTAssertEqual(board.string(forType: .string), "unchanged")
        let full = "https://auth.openai.com/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455&state="
            + String(repeating: "fake%2B%2F%3D", count: 100)
        state.authorizationURL = URL(string: full)
        XCTAssertEqual(state.copyLink(to: board), true)
        XCTAssertEqual(board.string(forType: .string), full)
        XCTAssertEqual(board.types?.contains(.init("org.nspasteboard.ConcealedType")), true)
        print("PASS: copy the full encoded sign-in link to a private test clipboard only when ready")
    }

    private static func restartPreference() {
        let suite = "CodexProfilesTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(RestartOnSwitch.enabled(in: defaults), true)
        defaults.set(false, forKey: RestartOnSwitch.key)
        XCTAssertEqual(RestartOnSwitch.enabled(in: defaults), false)
        defaults.set(true, forKey: RestartOnSwitch.key)
        XCTAssertEqual(RestartOnSwitch.enabled(in: defaults), true)
        print("PASS: Restart by default and honor the switch preference")
    }

    private static func presentation() throws {
        XCTAssertEqual(SessionMetadata.planName("promax"), "Pro Max")
        XCTAssertEqual(SessionMetadata.planName("prolite"), "Pro Lite")
        XCTAssertEqual(SessionMetadata.planName("unexpected"), nil)
        let usage = UsageSnapshot.parse([
            "rateLimitsByLimitId": ["secondary": ["primary": ["usedPercent": 5]], "unknown": NSNull()],
            "rateLimits": ["limitId": "codex", "primary": ["usedPercent": 24, "windowDurationMins": 300]],
            "ordinaryUsageAllowed": false
        ])
        XCTAssertEqual(usage.windows.count, 2)
        XCTAssertEqual(usage.summary, "5h · 76% left")
        XCTAssertEqual(usage.ordinaryUsageAllowed, false)
        var row = ProfileRow(id: "1234", profileID: UUID(), title: "user@example.com", email: "user@example.com",
                             avatarSymbol: nil, avatarColorToken: nil, createdAt: nil, lastLoadedAt: nil,
                             isCurrent: false, isUnsavedCurrent: false, usage: usage, shortcutNumber: 3)
        XCTAssertEqual(row.displayTitle(hideEmails: true), "Profile 3")
        XCTAssertEqual(row.limitsSummary, "5h · 76% left")
        XCTAssertEqual(row.usage?.restriction, "Included usage was unavailable at the last check.")
        XCTAssertEqual(row.warning, nil)
        row.usage = UsageSnapshot.parse([
            "rateLimits": ["primary": ["usedPercent": 100, "windowDurationMins": 300],
                           "secondary": ["usedPercent": 26, "windowDurationMins": 10080]],
            "ordinaryUsageAllowed": false
        ])
        XCTAssertEqual(row.limitsSummary, "5h · 0% left   7d · 74% left")
        XCTAssertEqual(row.usage?.restriction, "5h limit reached.")
        XCTAssertEqual(row.warning, nil)
        row.renewalWarning = "Renewal failed"
        XCTAssertEqual(row.warning, "Renewal failed")
        row.renewalWarning = nil
        row.usageError = .classify(.limitsUnavailable)
        XCTAssertEqual(row.warning, nil)
        row.usageError = .classify(.accessExpired)
        XCTAssertEqual(row.needsAttention, true)
        row.usageError = nil
        row.usage = usage
        XCTAssertEqual(row.switchHint(alwaysRestart: false).contains("restart ChatGPT"), true)
        row.liveSwitchAvailable = true
        XCTAssertEqual(row.switchHint(alwaysRestart: false), "Switch without restart")
        XCTAssertEqual(row.switchHint(alwaysRestart: true).contains("restart ChatGPT"), true)
        row.usage?.ordinaryUsageAllowed = nil
        row.usageError = .limits("Network error")
        XCTAssertEqual(row.limitsSummary, "5h · 76% left · cached")
        XCTAssertEqual(row.warning, nil)
        let deactivated = SessionRenewalError.classify(["message": "Workspace has been deactivated"])
        XCTAssertEqual(deactivated, .workspaceDeactivated)
        row.usageError = .classify(deactivated)
        XCTAssertEqual(row.warning, deactivated.localizedDescription)
        row.requiresSignIn = true
        XCTAssertEqual(row.limitsSummary, nil)
        XCTAssertEqual(row.warning, "Sign in again to reconnect this profile.")
        row.usage = nil
        XCTAssertEqual(row.needsAttention, true)
        XCTAssertEqual(row.limitsSummary, nil)
        print("PASS: plan labels, mixed quota buckets, cached readings, private names and restart hints")
    }

    private static func limits(_ suite: ProfileStoreTests) async throws {
        let auth = try SessionRenewalTests.auth("expected", expires: Date().addingTimeInterval(600))
        let cases: [(String, SessionRenewalError)] = [
            (#"{"accountId":"other","rateLimits":{"primary":{"usedPercent":20}}}"#, .wrongAccount),
            ("{}", .limitsUnavailable)
        ]
        for (result, expected) in cases {
            let cli = try SessionRenewalTests.script(suite, """
            IFS= read -r request
            print -r -- '{"id":0,"result":{}}'
            IFS= read -r request
            IFS= read -r request
            print -r -- '{"id":1,"result":{"type":"chatgptAuthTokens"}}'
            IFS= read -r request
            print -r -- '{"id":2,"result":\(result)}'
            """)
            do {
                _ = try await SessionRenewal.limits(executable: cli, auth: auth)
                preconditionFailure("Accepted an invalid reading")
            } catch { XCTAssertEqual(error as? SessionRenewalError, expected) }
        }
        print("PASS: do not replace saved limits with another workspace or an empty response")
    }
}
