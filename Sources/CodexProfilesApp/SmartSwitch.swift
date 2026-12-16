import Foundation
import SQLite3
import CryptoKit

// Reuse a recent check only for the exact saved credentials and quota reading.
struct CheckedLimits {
    let usage: UsageSnapshot
    let digest: SHA256.Digest

    init(_ usage: UsageSnapshot, auth: Data) {
        self.usage = usage
        digest = SHA256.hash(data: auth)
    }

    func matches(_ row: ProfileRow, auth: Data, now: Date = Date()) -> Bool {
        usage == row.usage && row.switchScore(at: now) != nil && digest == SHA256.hash(data: auth)
    }
}

extension ProfileRow {
    // Rank by the tightest window. A full weekly allowance cannot compensate
    // for an exhausted five-hour window, or vice versa.
    func switchScore(at now: Date) -> Double? {
        guard profileID != nil, !isCurrent, warning == nil, usageError == nil,
              let usage, usage.ordinaryUsageAllowed != false,
              (0...300).contains(now.timeIntervalSince(usage.fetchedAt)) else { return nil }
        let windows = usage.indicatorWindows
        guard windows.allSatisfy({ ($0.resetsAt ?? .distantFuture) > now }),
              let lowest = windows.map(\.remainingPercent).min(), lowest > 0 else { return nil }
        return lowest
    }

    static func rankedAlternatives(in rows: [ProfileRow], preferredPlan: String?, now: Date = Date(),
                                   includeUnverified: Bool = false) -> [ProfileRow] {
        rows.compactMap { row -> (ProfileRow, Double)? in
            if let score = row.switchScore(at: now) { return (row, score) }
            guard includeUnverified, !row.isCurrent, row.profileID != nil, row.warning == nil else { return nil }
            let windows = row.usage?.indicatorWindows ?? []
            let resetDue = windows.contains { ($0.resetsAt ?? .distantFuture) <= now }
            if !resetDue, row.usage?.ordinaryUsageAllowed == false || windows.contains(where: { $0.remainingPercent == 0 }) {
                return nil
            }
            // Older readings are hints for which account to verify first.
            let estimate = windows.map(\.remainingPercent).min() ?? 0
            return (row, row.usageError == nil ? estimate : -1)
        }.sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            if let preferredPlan, (a.0.plan == preferredPlan) != (b.0.plan == preferredPlan) {
                return a.0.plan == preferredPlan
            }
            return (a.0.lastLoadedAt ?? .distantPast) < (b.0.lastLoadedAt ?? .distantPast)
        }.map { $0.0 }
    }

    static func bestAlternative(in rows: [ProfileRow], preferredPlan: String?, now: Date = Date()) -> ProfileRow? {
        rankedAlternatives(in: rows, preferredPlan: preferredPlan, now: now).first
    }
}

struct LocalCodexChat: Identifiable, Equatable {
    let id: UUID
    let name: String
    var link: URL { URL(string: "codex://threads/" + id.uuidString.lowercased())! }

    // Desktop remembers a separate route per signed-in owner. Activity order
    // cannot identify the visible tab (another task could have just finished).
    static func current(in home: URL) -> Self? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let file = home.appendingPathComponent(".codex-global-state.sqlite")
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        let query = """
            SELECT coalesce(json_extract(tab.value, '$.route'), json_extract(tab.value, '$'))
            FROM settings owner JOIN settings tab
              ON tab.scope = 'electron-owner-atoms:' || json_extract(owner.value, '$')
            WHERE owner.scope = 'global' AND owner.key = 'electron-renderer-content-owner'
              AND length(json_extract(owner.value, '$')) = 64 AND tab.key = 'desktop-last-route-v1'
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let raw = sqlite3_column_text(statement, 0) else { return nil }
        let route = String(cString: raw)
        guard route.hasPrefix("/local/"), let id = UUID(uuidString: String(route.dropFirst(7))) else { return nil }
        return localChats(in: home, matching: id).first
    }

    static func recent(in home: URL) -> [Self] {
        localChats(in: home, matching: nil)
    }

    static func localChats(in home: URL, matching id: UUID?) -> [Self] {
        let file = home.appendingPathComponent("state_5.sqlite")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        let filter = id == nil
            ? "AND originator = 'Codex Desktop' AND trim(name) <> '' ORDER BY recency_at_ms DESC, updated_at_ms DESC LIMIT 12"
            : "AND originator IN ('Codex Desktop','codex_work_desktop') AND id = ? COLLATE NOCASE LIMIT 1"
        let query = """
            SELECT id, substr(coalesce(name, ''), 1, 90) FROM threads
            WHERE archived = 0 AND source = 'vscode' AND thread_source = 'user'
              AND attached_thread_parent_id IS NULL AND agent_role IS NULL \(filter)
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        if let id {
            sqlite3_bind_text(statement, 1, id.uuidString, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        var result: [Self] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let raw = sqlite3_column_text(statement, 0), let id = UUID(uuidString: String(cString: raw)),
                  let name = sqlite3_column_text(statement, 1) else { continue }
            result.append(Self(id: id, name: String(cString: name)))
        }
        return result
    }
}
