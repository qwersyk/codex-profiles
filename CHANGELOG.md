# Changelog

## 2.1

- Restore browser sign-in, session renewal and quota checks with current ChatGPT and standalone Codex CLI installations.
- Retry due sessions affected by the 2.0 CLI lookup failure. Keep revoked sessions paused until sign-in.
- Copy the full sign-in link with **Copy Link** or ⌘C, or use **Open Browser**. The private URL stays out of the window.
- Keep three toolbar actions for Remote, sign-in and local sign-out. File and profile commands remain in the menus.
- Show remaining limits on each row, flag cached readings and deactivated workspaces, and filter profiles with **Needs attention**.
- Add experimental Remote pairing and live switching with account checks, idle-task checks and an explicit restart option.
- Keep credential responses in memory, isolate temporary databases and protect new profile files and exports with owner-only permissions.
- Verify the linked SDK during packaging to preserve native Liquid Glass on supported macOS versions.

## 2.0

- Preserve refreshed credentials when switching; improve imports and session recovery.
- Add browser sign-in and configurable automatic or manual session renewal.
- Show cached usage limits, reset times, and available resets.
- Add an optional menu bar, ⌘0–9 profile switching, and a refined interface with email privacy.
