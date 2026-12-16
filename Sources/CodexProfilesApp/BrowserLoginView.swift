import AppKit
import SwiftUI

struct BrowserLoginView: View {
    let state: BrowserLoginState
    let cancelAction: () -> Void
    @ViewState private var copied = false
    @ViewState private var error: String?

    private var ready: Bool { state.authorizationURL != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    Circle().fill(Color.accentColor.opacity(0.12))
                    if ready {
                        Image(systemName: "globe")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Sign in to ChatGPT").font(.title3.weight(.semibold))
                    Text(error ?? (ready
                        ? "Continue in your browser or copy the link to use another browser on this Mac."
                        : "Preparing your sign-in link…"))
                        .font(.callout)
                        .foregroundStyle(error == nil ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                }
            }

            HStack(spacing: 10) {
                Button("Cancel", action: cancelAction)
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 12)
                Button {
                    copied = state.copyLink()
                    error = copied ? nil : "Could not copy the link. Try again or open it in your browser."
                } label: {
                    Label(copied ? "Copied" : "Copy Link", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minWidth: 80)
                }
                .keyboardShortcut("c", modifiers: .command)
                .disabled(!ready)
                .help("Copy the full sign-in link (⌘C)")
                Button("Open Browser") {
                    guard let url = state.authorizationURL else { return }
                    error = NSWorkspace.shared.open(url) ? nil : "Could not open your browser. Copy the link and open it manually."
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!ready)
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 432)
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            copied = false
        }
    }
}
