import AberrantCore
import AppKit
import SwiftUI

/// One left-nav entry. Adding a section is one case plus its pane in `SettingsView.pane`.
public enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case agents

    public var id: String { rawValue }
    var title: String { "Agents" }
    var symbol: String { "cpu" }
}

public struct AberrantSettingsView: View {
    let configDirectory: URL
    @State private var selection = SettingsSection.agents
    @Environment(\.chromeTheme) private var chrome

    public init(configDirectory: URL) {
        self.configDirectory = configDirectory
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
        }
    }
}

private struct AgentsPane: View {
    let configDirectory: URL
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        let agents = (try? ConfigLoader.load(from: configDirectory).agents) ?? AgentOverrides()
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Agents").textStyle(.hudTitle).foregroundStyle(chrome.strongForeground.swiftUIColor)
                Text("Leave a path blank to use the command on your PATH.").textStyle(.secondary)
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
        .padding(16)
        .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(chrome.border.swiftUIColor))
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

/// Resolves the agent binary and reads its version off the main thread.
enum AgentProbe {
    struct Result {
        var found: Bool
        var path = ""
        var version = ""
        var error = ""
    }

    static func check(binary: String, command: String) async -> Result {
        await Task.detached {
            let path: String
            if binary.isEmpty {
                let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
                guard let resolved = run(shell, ["-ilc", "command -v \(command)"]), !resolved.isEmpty else {
                    return Result(found: false, error: "\(command) is not on your PATH. Choose the binary.")
                }
                path = resolved.split(separator: "\n").last.map(String.init) ?? resolved
            } else {
                path = (binary as NSString).expandingTildeInPath
            }
            guard FileManager.default.isExecutableFile(atPath: path) else {
                return Result(found: false, error: "\(path) is not an executable file.")
            }
            guard let version = run(path, ["--version"]) else {
                return Result(found: false, error: "\(path) --version did not answer within 3 seconds.")
            }
            let number = version.firstMatch(of: /\d+(\.\d+)+/).map { String($0.output.0) } ?? version
            return Result(found: true, path: (path as NSString).abbreviatingWithTildeInPath, version: number)
        }.value
    }

    /// Nil on launch failure, non-zero exit, or the 3 s timeout.
    private static func run(_ executable: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning, Date() < deadline { usleep(20_000) }
        guard !process.isRunning else { process.terminate(); return nil }
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(bytes: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
