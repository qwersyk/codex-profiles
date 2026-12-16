import SwiftUI

@main
struct CodexProfilesApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var updates = UpdateChecker()
    @AppStorage("check_updates") private var checkUpdates = true
    @Environment(\.openWindow) private var openWindow
    @AppStorage(RestartOnSwitch.key) private var restartOnProfileSwitch = RestartOnSwitch.defaultValue
    @AppStorage("show_menu_bar") private var showMenuBar = false
    @AppStorage("hide_emails") private var hideEmails = false
    @AppStorage("show_search") private var showSearch = false
    @AppStorage("renew_inactive_sessions") private var renewInactiveSessions = true
    @AppStorage("renewal_lead_days") private var renewalLeadDays = 1
    @AppStorage("sort_order") private var sortOrderRaw = SortOrder.recent.rawValue
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private func shortcutTitle(_ row: ProfileRow) -> String {
        let name = row.displayTitle(hideEmails: hideEmails)
        return (row.isCurrent ? "✓ " : "") + name
    }

    var body: some Scene {
        Window("Codex Profiles", id: "profiles") {
            ContentView(model: model)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task {
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        if !model.isWorking && !model.smartSwitchPresented {
                            model.reload()
                            model.refreshUsage(all: true)
                            await updates.check(manual: false)
                        }
                    }
                }
                .task {
                    appDelegate.reopenWindow = { openWindow(id: "profiles") }
                    appDelegate.onTerminate = { model.liveSwitch.close(); model.remote.shutdown() }
                    appDelegate.setOpenHandler { urls in
                        Task { await model.importFiles(urls) }
                    }
                    model.startMaintenance()
                    updates.start()
                }
        }
        .defaultSize(width: 560, height: 430)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await updates.check(manual: true) } }
                    .disabled(updates.checking)
                Toggle("Automatically Check for Updates", isOn: $checkUpdates)
            }
            CommandGroup(replacing: .newItem) {
                Button("Save Current Profile") {
                    NotificationCenter.default.post(name: .saveCurrentProfile, object: nil)
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(model.isWorking || !model.currentProfile.isAvailable)
            }
            CommandGroup(after: .toolbar) {
                Toggle("Show in Menu Bar", isOn: $showMenuBar)
                Toggle("Hide Email Addresses", isOn: $hideEmails)
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                Toggle("Show Search", isOn: $showSearch)
                    .keyboardShortcut("f", modifiers: .command)
                Picker("Sort Profiles", selection: $sortOrderRaw) {
                    ForEach(SortOrder.allCases) { order in Text(order.rawValue).tag(order.rawValue) }
                }
            }
            CommandMenu("Profiles") {
                Button("Smart Switch") {
                    openWindow(id: "profiles")
                    Task { await model.quickSwitch() }
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(model.isWorking || model.smartSwitchPresented)
                Button("Switch & Reopen Chat…") {
                    openWindow(id: "profiles")
                    model.smartSwitchPresented = true
                }
                .disabled(model.isWorking || model.smartSwitchPresented)
                Button("Sign In New Profile") { Task { await model.startBrowserLoginProfile() } }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(model.isWorking)
                Button("Import Profile…") { Task { await model.importProfileFromPanel() } }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(model.isWorking)
                Button("Import Backup…") { Task { await model.importArchiveFromPanel() } }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                    .disabled(model.isWorking)
                Button("Export All…") { Task { await model.exportAllProfiles() } }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.isWorking)
                Divider()
                Toggle("Renew Inactive Sessions Automatically", isOn: $renewInactiveSessions)
                    .help("Renew inactive sessions while this app is running. Does not extend subscriptions.")
                Picker("Renew Before Token Expiry", selection: $renewalLeadDays) {
                    ForEach(1...7, id: \.self) { days in
                        Text(days == 1 ? "1 day" : "\(days) days").tag(days)
                    }
                }
                .disabled(!renewInactiveSessions)
                Button("Refresh Current Limits") { model.reload(); model.refreshUsage(force: true) }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.isWorking)
                Button("Refresh All Limits") { model.reload(); model.refreshUsage(all: true, force: true) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.isWorking)
                Divider()
                Toggle("Always Restart ChatGPT When Switching", isOn: $restartOnProfileSwitch)
                    .help("Switching without restart is available when Remote is attached and the current profile is saved.")
                Menu("Switch with Restart") {
                    ForEach(model.rows(sortedBy: SortOrder(rawValue: sortOrderRaw) ?? .recent).filter { $0.profileID != nil }) { row in
                        Button(shortcutTitle(row)) { Task { await model.loadProfile(row, forceRestart: true) } }
                            .disabled(model.isWorking)
                    }
                }
                Menu("Switch to Profile") {
                    ForEach(model.rows(sortedBy: SortOrder(rawValue: sortOrderRaw) ?? .recent).filter { $0.profileID != nil }) { row in
                        if let number = row.shortcutNumber {
                            Button(shortcutTitle(row)) { Task { await model.loadProfile(row) } }
                                .keyboardShortcut(KeyEquivalent(Character(String(number))), modifiers: .command)
                                .disabled(model.isWorking || row.isCurrent)
                        } else {
                            Button(shortcutTitle(row)) { Task { await model.loadProfile(row) } }
                                .disabled(model.isWorking || row.isCurrent)
                        }
                    }
                }
                Button("Sign Out Locally") { Task { await model.logoutCodex() } }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .disabled(model.isWorking)
            }
        }
        MenuBarExtra("Codex Profiles", systemImage: "person.crop.rectangle.stack", isInserted: $showMenuBar) {
            ProfileMenuBarView(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct ProfileMenuBarView: View {
    @AppStorage(RestartOnSwitch.key) private var restartOnProfileSwitch = RestartOnSwitch.defaultValue
    @ObservedObject var model: AppModel
    @AppStorage("sort_order") private var sortOrderRaw = SortOrder.recent.rawValue
    @AppStorage("hide_emails") private var hideEmails = false
    @Environment(\.openWindow) private var openWindow
    @ViewState private var hoveredProfileID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Codex Profiles").font(.headline)
                Spacer()
                Button { model.refreshUsage(all: true, force: true) } label: {
                    Image(systemName: "arrow.clockwise")
                }.buttonStyle(.plain).help("Refresh all limits")
                    .disabled(model.isWorking || !model.loadingUsage.isEmpty)
            }
            if model.profiles.isEmpty { Text("Save a profile in the main window.").foregroundStyle(.secondary) }
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(model.rows(sortedBy: SortOrder(rawValue: sortOrderRaw) ?? .recent).filter { $0.profileID != nil }) { row in
                        Button { Task { await model.loadProfile(row) } } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.displayTitle(hideEmails: hideEmails))
                                        .font(.subheadline.weight(.medium)).lineLimit(1)
                                    if let summary = row.limitsSummary {
                                        Text(summary)
                                            .font(.caption).lineLimit(1).minimumScaleFactor(0.85)
                                            .foregroundStyle(row.usage?.ordinaryUsageAllowed == false ? Color.orange : Color.secondary)
                                    }
                                }
                                Spacer()
                                if let warning = row.warning {
                                    Image(systemName: "exclamationmark.circle")
                                        .foregroundStyle(.orange).accessibilityLabel(warning)
                                }
                                ResetBadge(count: row.usage?.availableResets)
                                if let number = row.shortcutNumber {
                                    Text("⌘\(number)").font(.caption2).foregroundStyle(.tertiary)
                                }
                                if row.isSwitching {
                                    ProgressView().controlSize(.mini).frame(width: 12, height: 12)
                                }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 6).contentShape(Rectangle())
                            .background(Color.accentColor.opacity(hoveredProfileID == row.id && !model.isWorking ? 0.18 : row.isCurrent ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain).disabled(model.isWorking)
                        .onHover { hovering in
                            if hovering { hoveredProfileID = row.id }
                            else if hoveredProfileID == row.id { hoveredProfileID = nil }
                        }
                        .help([row.isCurrent ? "Current profile" : row.switchHint(alwaysRestart: restartOnProfileSwitch),
                               row.warning].compactMap { $0 }.joined(separator: "\n"))
                    }
                }
            }
            // A menu-bar popover proposes an unconstrained height. A ScrollView's
            // intrinsic height is zero, so provide a concrete viewport for its rows.
            .frame(height: min(300, CGFloat(model.profiles.count) * 48))
            if model.switchingProfileID != nil { Text(model.progressText).font(.caption).foregroundStyle(.secondary) }
            if let error = model.errorMessage { Text(error).font(.caption).foregroundStyle(.red).lineLimit(3) }
            Divider()
            HStack {
                Button("Open Window") { openWindow(id: "profiles"); NSApp.activate(ignoringOtherApps: true) }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.disabled(model.isWorking)
            }
        }
        .padding(12).frame(width: 270)
        .task {
            // Present cached rows first; disk and network work must not delay the popover.
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            model.startMaintenance()
            model.refreshUsage(all: true)
        }
        .onDisappear { hoveredProfileID = nil }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var reopenWindow: (() -> Void)?
    var onTerminate: (() -> Void)?
    private var pendingURLs: [URL] = []
    private var openHandler: (([URL]) -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { reopenWindow?() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    func setOpenHandler(_ handler: @escaping ([URL]) -> Void) {
        openHandler = handler
        flushPendingURLs()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        enqueue(urls)
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        enqueue(filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }

    private func enqueue(_ urls: [URL]) {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return }

        if let openHandler {
            openHandler(fileURLs)
        } else {
            pendingURLs.append(contentsOf: fileURLs)
        }
    }

    private func flushPendingURLs() {
        guard let openHandler, !pendingURLs.isEmpty else { return }
        let urls = pendingURLs
        pendingURLs.removeAll()
        openHandler(urls)
    }
}

extension Notification.Name {
    static let saveCurrentProfile = Notification.Name("saveCurrentProfile")
}
