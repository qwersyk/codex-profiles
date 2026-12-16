import SwiftUI

struct SmartSwitchView: View {
    @ObservedObject var model: AppModel
    @AppStorage("hide_emails") private var hideEmails = false
    @AppStorage(RestartOnSwitch.key) private var restart = RestartOnSwitch.defaultValue
    @ViewState private var checking = true
    @ViewState private var retry = 0
    @ViewState private var selectedID: UUID?
    @ViewState private var chats: [LocalCodexChat] = []
    @ViewState private var chatID: UUID?

    var body: some View {
        let options = model.smartCandidates
        let target = options.first { $0.profileID == selectedID }
        let chat = chats.first { $0.id == chatID }
        let willRestart = restart || target?.liveSwitchAvailable != true
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "wand.and.stars").font(.title2).foregroundStyle(Color.accentColor)
                Text("Switch & Reopen Chat").font(.title2.weight(.semibold))
                Spacer()
                if !checking {
                    Button { checking = true; retry += 1 } label: {
                        Label("Refresh Limits", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }.buttonStyle(.borderless).help("Refresh limits")
                }
            }
            if checking {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.isRenewingSession ? "Renewing session…" : "Checking available profiles…")
                        .foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 70)
            } else if options.isEmpty {
                Text("No other profile has confirmed limits available. Check sign-in and refresh to try again.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("Switch to").foregroundStyle(.secondary)
                        Picker("Profile", selection: $selectedID) {
                            if target == nil { Text("Choose a profile").tag(UUID?.none) }
                            ForEach(options) { row in
                                Text(row.displayTitle(hideEmails: hideEmails)).tag(row.profileID)
                            }
                        }.labelsHidden().frame(width: 277)
                    }
                    if let target {
                        GridRow {
                            Text(target.plan ?? "Limits").foregroundStyle(.secondary)
                            Text(target.limitsSummary ?? "").monospacedDigit().font(.callout)
                        }
                    }
                    if !chats.isEmpty {
                        GridRow {
                            Text("Reopen").foregroundStyle(.secondary)
                            Picker("Local Codex chat", selection: $chatID) {
                                Text("No chat").tag(UUID?.none)
                                Divider()
                                ForEach(chats) { chat in
                                    Text(String(chat.name.prefix(46))).tag(Optional(chat.id))
                                }
                            }.labelsHidden().frame(width: 277)
                        }
                    }
                }
                Text(willRestart ? "ChatGPT will restart if open. Finish active tasks first." : "ChatGPT will switch without restarting.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { model.smartSwitchPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Switch") {
                    guard let id = target?.profileID else { return }
                    model.smartSwitchPresented = false
                    Task { await model.confirmSmartSwitch(to: id, chat: chat) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(checking || target == nil || model.isWorking)
            }
        }
        .padding(22).frame(width: 420)
        .task(id: retry) {
            checking = true
            async let recent = model.recentChats()
            await model.prepareSmartSwitch(force: retry > 0)
            chats = await recent
            if !chats.contains(where: { $0.id == chatID }) { chatID = nil }
            selectedID = model.recommendedProfile?.profileID
            checking = false
        }
    }
}
