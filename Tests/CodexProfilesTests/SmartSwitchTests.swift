import Foundation
import SQLite3

enum SmartSwitchTests {
    static func run(in home: URL) throws {
        let now = Date()
        func candidate(_ used: [Double], age: Double = 0, current: Bool = false) -> ProfileRow {
            let id = UUID()
            let windows = used.enumerated().map { index, value in
                UsageWindow(id: "codex:\(index)", bucket: "Codex", usedPercent: value,
                            durationMinutes: index == 0 ? 300 : 10080, resetsAt: now.addingTimeInterval(3600))
            }
            return ProfileRow(id: id.uuidString, profileID: id, title: "Test", email: nil, avatarSymbol: nil,
                              avatarColorToken: nil, createdAt: nil, lastLoadedAt: nil, isCurrent: current,
                              isUnsavedCurrent: false, usage: UsageSnapshot(fetchedAt: now.addingTimeInterval(-age), windows: windows))
        }
        let best = candidate([12, 21])
        let active = candidate([0, 0], current: true)
        var failed = candidate([0, 0]), expired = failed, denied = failed
        failed.usageError = .limits("Offline")
        expired.requiresSignIn = true
        denied.usage?.ordinaryUsageAllowed = false
        let excluded = [active, failed, expired, denied, candidate([0, 100]), candidate([100, 0]),
                        candidate([]), candidate([0, 0], age: 301)]
        XCTAssertEqual(ProfileRow.bestAlternative(in: excluded, preferredPlan: nil, now: now), nil)
        let rows = excluded + [candidate([0, 50]), candidate([40, 0]), best]
        XCTAssertEqual(ProfileRow.bestAlternative(in: rows, preferredPlan: nil, now: now), best)
        var samePlan = candidate([21, 12])
        samePlan.plan = "Team"
        XCTAssertEqual(ProfileRow.bestAlternative(in: [best, samePlan], preferredPlan: "Team", now: now), samePlan)
        print("PASS: Smart Switch ranks fresh usable profiles by the tightest window")

        let auth = Data("fixture".utf8)
        let checked = CheckedLimits(best.usage!, auth: auth)
        XCTAssertEqual(checked.matches(best, auth: auth, now: now), true)
        XCTAssertEqual(checked.matches(best, auth: Data("rotated".utf8), now: now), false)
        XCTAssertEqual(checked.matches(best, auth: auth, now: now.addingTimeInterval(301)), false)
        var broken = best
        broken.requiresSignIn = true
        XCTAssertEqual(checked.matches(broken, auth: auth, now: now), false)
        let stale = candidate([1, 2], age: 301)
        let order = ProfileRow.rankedAlternatives(in: [active, expired, denied, best, stale, candidate([100, 0])],
                                                 preferredPlan: nil, now: now, includeUnverified: true)
        XCTAssertEqual(order, [stale, best])
        XCTAssertEqual(checked.matches(stale, auth: auth, now: now), false)
        print("PASS: Quick switch reuses matching fresh readings and excludes exhausted sessions")

        let url = home.appendingPathComponent("state_5.sqlite")
        XCTAssertEqual(LocalCodexChat.recent(in: home), [])
        XCTAssertEqual(FileManager.default.fileExists(atPath: url.path), false)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let chat = LocalCodexChat(id: UUID(), name: "Code review")
        let sql = """
            CREATE TABLE threads(id TEXT, name TEXT, source TEXT DEFAULT 'vscode', archived INTEGER DEFAULT 0,
              originator TEXT DEFAULT 'Codex Desktop', thread_source TEXT DEFAULT 'user', agent_role TEXT,
              attached_thread_parent_id TEXT, recency_at_ms INTEGER, updated_at_ms INTEGER);
            INSERT INTO threads(id, name) VALUES ('\(chat.id)', 'Code review'), ('not-a-uuid','Invalid');
            INSERT INTO threads(id, name, thread_source) VALUES ('\(UUID())','Web','chatgpt_handoff');
            INSERT INTO threads(id, name, originator) VALUES ('\(UUID())','Other','codex_work_desktop');
            INSERT INTO threads(id, name, archived) VALUES ('\(UUID())','Old',1);
            INSERT INTO threads(id, name, attached_thread_parent_id) VALUES ('\(UUID())','Side','parent');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(LocalCodexChat.recent(in: home), [chat])
        XCTAssertEqual(chat.link.absoluteString, "codex://threads/" + chat.id.uuidString.lowercased())
        // A different owner and a more recently updated chat must not change the selection.
        var routes: OpaquePointer?
        XCTAssertEqual(sqlite3_open(home.appendingPathComponent(".codex-global-state.sqlite").path, &routes), SQLITE_OK)
        defer { sqlite3_close(routes) }
        let owner = String(repeating: "a", count: 64)
        let other = String(repeating: "b", count: 64)
        let routing = """
            CREATE TABLE settings(scope TEXT, key TEXT, value TEXT);
            INSERT INTO settings VALUES ('global','electron-renderer-content-owner','"\(owner)"'),
                ('electron-owner-atoms:\(other)','desktop-last-route-v1','"/local/\(UUID())"'),
                ('electron-owner-atoms:\(owner)','desktop-last-route-v1','{"route":"/local/\(chat.id)"}');
            """
        XCTAssertEqual(sqlite3_exec(routes, routing, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO threads(id,name,recency_at_ms) VALUES ('\(UUID())','Newer',1)", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(LocalCodexChat.current(in: home), chat)
        let cloud = "UPDATE settings SET value = json_quote('/c/\(chat.id)') WHERE scope='electron-owner-atoms:\(owner)'"
        XCTAssertEqual(sqlite3_exec(routes, cloud, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(LocalCodexChat.current(in: home), nil)
        print("PASS: Only valid local Codex chat links, excluding handoffs, archived and attached chats")

        func release(_ tag: String, preview: Bool = false) -> AppRelease {
            AppRelease(tag_name: tag, draft: false, prerelease: preview, assets: [.init(name: "Codex-Profiles-arm64.dmg")])
        }
        XCTAssertEqual(try release("v2.10").newerVersion(than: "2.9.4"), "2.10")
        XCTAssertEqual(try release("2.2.0").newerVersion(than: "2.2"), nil)
        XCTAssertEqual(try release("2.1.1").newerVersion(than: "2.2"), nil)
        XCTAssertThrowsError(try release("3.0", preview: true).newerVersion(than: "2.2"))
        XCTAssertThrowsError(try release("../other").newerVersion(than: "2.2"))
        #if arch(arm64)
        XCTAssertEqual(release("2.3").download?.absoluteString,
                       "https://github.com/qwersyk/codex-profiles/releases/download/2.3/Codex-Profiles-arm64.dmg")
        #endif
        print("PASS: Stable GitHub update selection, numeric versions and fixed download origin")
    }
}
