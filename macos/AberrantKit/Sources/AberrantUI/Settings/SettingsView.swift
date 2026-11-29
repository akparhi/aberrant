import AberrantCore
import AppKit
import SwiftUI

/// One left-nav entry. Adding a section is one case, its title and symbol, and its pane in `AberrantSettingsView.pane`.
public enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case agents
    case permissions

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .agents: "Agents"
        case .permissions: "Permissions"
        }
    }

    var symbol: String {
        switch self {
        case .agents: "cpu"
        case .permissions: "lock.shield"
        }
    }
}

public struct AberrantSettingsView: View {
    let configDirectory: URL
    @ObservedObject var permissions: PermissionsModel
    @State private var selection = SettingsSection.agents
    @Environment(\.chromeTheme) private var chrome

    public init(configDirectory: URL, permissions: PermissionsModel) {
        self.configDirectory = configDirectory
        self.permissions = permissions
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsSection.allCases) { section in
                    let selected = section == selection
                    Button { selection = section } label: {
                        HStack(spacing: 8) {
                            Image(systemName: section.symbol).font(.system(size: 15))
                                .foregroundStyle((selected ? chrome.accent : chrome.mutedForeground).swiftUIColor)
                            Text(section.title).textStyle(.secondary).foregroundStyle(chrome.foreground.swiftUIColor)
                            Spacer()
                        }
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(selected ? chrome.selection.swiftUIColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(10).frame(width: 190).background(chrome.background.swiftUIColor)
            .overlay(alignment: .trailing) { Rectangle().fill(chrome.border.swiftUIColor).frame(width: 1) }
            ScrollView { pane.padding(24) }.frame(maxWidth: .infinity).background(chrome.surface.swiftUIColor)
        }
        .frame(minWidth: 720, minHeight: 480)
    }

    @ViewBuilder private var pane: some View {
        switch selection {
        case .agents: AgentsPane(configDirectory: configDirectory)
        case .permissions:
            PermissionsPane(
                snapshot: permissions.snapshot,
                requesting: permissions.requesting,
                failedRequest: permissions.failedRequest,
                unfinishedRequest: permissions.unfinishedRequest,
                agentsNeedRestart: permissions.agentsNeedRestart,
                onRequest: { permission in Task { await permissions.request(permission) } },
                onOpenSettings: permissions.openSettings
            )
            .task { await permissions.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await permissions.refresh() }
            }
        }
    }
}

private struct SettingsCard: ViewModifier {
    @Environment(\.chromeTheme) private var chrome

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(chrome.border.swiftUIColor))
    }
}

extension View {
    func settingsCard() -> some View { modifier(SettingsCard()) }
}

private struct AgentsPane: View {
    let configDirectory: URL
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        let agents = (try? ConfigLoader.load(from: configDirectory).agents) ?? AgentOverrides()
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Agents").textStyle(.hudTitle).foregroundStyle(chrome.strongForeground.swiftUIColor)
                Text("Enter a command name or a path. Leave it blank to use the default command on your PATH.").textStyle(.secondary)
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
            AgentCard(command: "claude", name: "Claude", symbol: "sparkle", binaryKey: .claudeBinary, argsKey: .claudeArgs,
                      initial: agents.claude, configDirectory: configDirectory)
            AgentCard(command: "codex", name: "Codex", symbol: "terminal", binaryKey: .codexBinary, argsKey: .codexArgs,
                      initial: agents.codex, configDirectory: configDirectory)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AgentCard: View {
    let command: String
    let name: String
    let symbol: String
    let binaryKey: AgentOverrides.Key
    let argsKey: AgentOverrides.Key
    let configDirectory: URL
    @State private var binary: String
    @State private var arguments: String
    @State private var probe: AgentProbe.Result?
    @Environment(\.chromeTheme) private var chrome

    init(command: String, name: String, symbol: String, binaryKey: AgentOverrides.Key, argsKey: AgentOverrides.Key,
         initial: AgentOverrides.Agent, configDirectory: URL) {
        (self.command, self.name, self.symbol, self.binaryKey, self.argsKey, self.configDirectory) =
            (command, name, symbol, binaryKey, argsKey, configDirectory)
        _binary = State(initialValue: initial.binary ?? "")
        _arguments = State(initialValue: initial.arguments ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: symbol).foregroundStyle(chrome.accent.swiftUIColor)
                Text(name).textStyle(.tooltipTitle).foregroundStyle(chrome.strongForeground.swiftUIColor)
                Spacer()
                if let probe {
                    Circle().fill((probe.found ? chrome.success : chrome.danger).swiftUIColor).frame(width: 7, height: 7)
                    Text(probe.found ? "Found · \(probe.version)" : "Not found").textStyle(.caption)
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                }
            }
            row("Binary path") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        field(command, text: $binary) { commit(binaryKey, binary) }
                        Button { choose() } label: { Image(systemName: "folder") }.buttonStyle(.borderless)
                    }
                    if let probe {
                        Text(probe.found ? probe.path : probe.error).textStyle(.caption)
                            .foregroundStyle((probe.found ? chrome.mutedForeground : chrome.danger).swiftUIColor)
                    }
                }
            }
            row("Launch arguments") { field("", text: $arguments) { commit(argsKey, arguments) } }
        }
        .settingsCard()
        .task(id: binary.isEmpty) { await refresh() }
    }

    private func row(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).textStyle(.secondary).foregroundStyle(chrome.foreground.swiftUIColor).frame(width: 140, alignment: .leading)
            content()
        }
    }

    private func field(_ placeholder: String, text: Binding<String>, onCommit: @escaping () -> Void) -> some View {
        TextField(placeholder, text: text).textStyle(.monoCaption).textFieldStyle(.roundedBorder)
            .onSubmit(onCommit)
    }

    private func commit(_ key: AgentOverrides.Key, _ value: String) {
        try? AgentOverrides.write(key, value: value, inDirectory: configDirectory)
        if key == binaryKey { Task { await refresh() } }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        binary = url.path
        commit(binaryKey, binary)
    }

    private func refresh() async {
        probe = await AgentProbe.check(binary: binary, command: command)
    }
}

/// Resolves the agent binary and reads its version off the main thread, through the same login shell a tab launches it in.
enum AgentProbe {
    struct Result {
        var found: Bool
        var path = ""
        var version = ""
        var error = ""
    }

    /// The shell the probe runs in. Tabs type the agent command into `$SHELL`, so the default is an interactive login shell.
    struct Shell {
        var path = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var flags = ["-ilc"]
        var environment: [String: String]?
    }

    static let timeout: TimeInterval = 5

    /// A `binary` without `/` or a leading `~` is a command name looked up on the shell's PATH; blank means `command`.
    static func check(binary: String, command: String, shell: Shell = Shell()) async -> Result {
        await Task.detached {
            let path: String
            if binary.contains("/") || binary.hasPrefix("~") {
                path = (binary as NSString).expandingTildeInPath
            } else {
                let name = binary.isEmpty ? command : binary
                let lookup = run(shell, script: #"command -v -- "$0""#, argument: name)
                guard case .exited(0, let stdout, _) = lookup,
                      let resolved = stdout.split(separator: "\n").last.map(String.init), resolved.hasPrefix("/") else {
                    return Result(found: false, error: "\(name) is not on your PATH. Choose the binary.")
                }
                path = resolved
            }
            guard FileManager.default.isExecutableFile(atPath: path) else {
                return Result(found: false, error: "\(path) is not an executable file.")
            }
            switch run(shell, script: #"exec "$0" --version"#, argument: path) {
            case .exited(0, let stdout, _):
                let number = stdout.firstMatch(of: /\d+(\.\d+)+/).map { String($0.output.0) } ?? stdout
                return Result(found: true, path: (path as NSString).abbreviatingWithTildeInPath, version: number)
            case .exited(let code, _, let stderr):
                let reason = stderr.split(separator: "\n").first.map { ": \($0)" } ?? ""
                return Result(found: false, error: "\(path) --version exited with code \(code)\(reason)")
            case .timedOut:
                return Result(found: false, error: "\(path) --version did not answer within \(Int(timeout)) seconds.")
            case .launchFailed(let message):
                return Result(found: false, error: "Could not start \(shell.path): \(message)")
            }
        }.value
    }

    private enum Outcome {
        case exited(Int32, stdout: String, stderr: String)
        case timedOut
        case launchFailed(String)
    }

    /// Runs `script` with `argument` as `$0`, so the argument is never parsed as shell code.
    private static func run(_ shell: Shell, script: String, argument: String) -> Outcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell.path)
        process.arguments = shell.flags + [script, argument]
        if let environment = shell.environment { process.environment = environment }
        process.standardInput = FileHandle.nullDevice
        let stdout = Pipe(), stderr = Pipe()
        (process.standardOutput, process.standardError) = (stdout, stderr)
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { return .launchFailed(error.localizedDescription) }
        // Drain both pipes concurrently so a chatty child cannot block on a full pipe.
        let output = Drained()
        let drained = DispatchGroup()
        DispatchQueue.global().async(group: drained) { output.stdout = read(stdout) }
        DispatchQueue.global().async(group: drained) { output.stderr = read(stderr) }
        guard exited.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            return .timedOut
        }
        // A grandchild that inherited the pipes could hold them open; never wait on it for long.
        guard drained.wait(timeout: .now() + 1) == .success else { return .timedOut }
        return .exited(process.terminationStatus, stdout: output.stdout, stderr: output.stderr)
    }

    private static func read(_ pipe: Pipe) -> String {
        (String(bytes: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Written by the two drain blocks, read only after the group they run in has finished.
    private final class Drained: @unchecked Sendable {
        var stdout = ""
        var stderr = ""
    }
}
