import Foundation

/// Launch Services can find a renamed or relocated desktop app. The helper also
/// runs outside the GUI, so keep its search independent of the shell's PATH.
public struct CodexCLI {
    public let candidates: [String]
    public init(desktopURL: URL? = nil,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                applications: [String] = ["/Applications/ChatGPT.app", "/Applications/Codex.app"],
                systemBins: [String] = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"]) {
        var paths = [environment["CODEX_PROFILES_CLI"]].compactMap { $0 }
        for app in [desktopURL?.path].compactMap({ $0 }) + applications {
            let resources = app + "/Contents/Resources/"
            paths += [resources + "codex-cli/bin/codex",
                      resources + "codex-cli/CodexCLI.app/Contents/MacOS/codex",
                      resources + "codex"]
        }
        if let runtime = environment["CODEX_APP_RUNTIME_CLI_PATH"] { paths.append(runtime) }
        paths += [home.path + "/.local/bin/codex",
                  home.path + "/.codex/packages/standalone/current/bin/codex"] + systemBins
        var seen = Set<String>()
        candidates = paths.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
    }

    public var executable: URL? {
        let fm = FileManager.default
        return candidates.first { path in
            var directory: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &directory) && !directory.boolValue
                && fm.isExecutableFile(atPath: path)
        }.map { URL(fileURLWithPath: $0) }
    }

    // The launcher execs a sibling app with a literal "bin/../" in argv[0].
    // Keep the exact spellings for runtime PID verification, including symlinks.
    var runtimePaths: [String] {
        candidates.flatMap { path -> [String] in
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            var paths = [path, resolved]
            for entry in Set(paths) where entry.hasSuffix("/bin/codex") {
                paths.append(String(entry.dropLast("codex".count)) + "../CodexCLI.app/Contents/MacOS/codex")
            }
            return paths
        }
    }

    public var version: String? {
        guard let executable else { return nil }
        var dir = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        if dir.lastPathComponent == "bin" { dir.deleteLastPathComponent() }
        else if dir.path.hasSuffix("/CodexCLI.app/Contents/MacOS") {
            for _ in 0..<3 { dir.deleteLastPathComponent() }
        } else { return nil }
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("codex-package.json")),
              let version = try? JSON(data: data)["version"].string,
              version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+[A-Za-z0-9.+-]{0,48}$"#, options: .regularExpression) != nil else { return nil }
        return version
    }

    public static let missingMessage = "Codex CLI not found. Install ChatGPT or Codex CLI, then try again."
}
