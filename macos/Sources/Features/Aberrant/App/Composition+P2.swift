import Foundation
import os
import AberrantCore

extension Composition {
    private static let launchLogger = Logger(subsystem: "aberrant", category: "launch")
    /// A tty in canonical mode holds at most `MAX_CANON` bytes of a line. Input typed at launch arrives before the
    /// shell's line editor takes over, so a longer launcher line silently never runs.
    private static let maxTypedLine = 1024

    /// Wires notifications and writes the launch files that agent launchers point at. Status, hooks and the theme
    /// switcher are wired in the composition itself.
    func wireP2() {
        let recorder = tokens.harnessEnabled ? RecordedNotificationDelivery() : nil
        notificationRecorder = recorder
        let delivery: NotificationDelivery = recorder ?? SystemNotificationDelivery()
        let notifications = Notifications(store: store, delivery: delivery) { [controller] in controller.window }
        effectObservers.append(notifications.observe)

        do {
            launchFiles = try AgentLaunchFiles.write(to: Self.agentDirectory, aberrantExecutable: Self.aberrantExecutable)
        } catch {
            Self.launchLogger.error("Could not write the agent launch files: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A terminal tab opens in its project's directory. A new tab also runs its launcher, typed into the login shell
    /// so the tab outlives the agent, or as the surface's command in exec mode. A restored tab types nothing.
    func surfaceConfiguration(for tab: AberrantCore.Tab, runsLauncher: Bool) -> Ghostty.SurfaceConfiguration {
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = store.state.projects.first { $0.id == tab.project }?.cwd.path
        guard runsLauncher, case .terminal(let session) = tab.content, let id = session.launcher,
              var launcher = store.config.launchers.first(where: { $0.id == id }) else { return config }
        if let prompt = session.initialPrompt { launcher.run += " " + Self.shellWord(prompt) }
        let command = if let launchFiles {
            LauncherTemplate.expand(launcher, launchFiles: launchFiles, aberrantExecutable: Self.aberrantExecutable, agents: store.config.agents)
        } else {
            launcher.run.replacing(/\{(?:claude|codex)\.flags\}/, with: "")
        }
        switch launcher.mode {
        case .initialInput: config.initialInput = Self.typedLine(command, launcher: launcher.id)
        // Ghostty runs the command as `exec -l <command>`, which cannot start with the `( … )` of `{claude.flags}`.
        case .exec: config.command = "/bin/sh -c " + Self.shellWord(command)
        }
        return config
    }

    /// The command as typed, or, when it would not fit one tty line, a line that sources it from a file.
    private static func typedLine(_ command: String, launcher: LauncherID) -> String {
        let line = command + "\n"
        guard line.utf8.count >= maxTypedLine else { return line }
        let script = agentDirectory.appending(path: "launcher-\(launcher.rawValue).sh")
        do {
            try Data(line.utf8).write(to: script, options: .atomic)
        } catch {
            launchLogger.error("Could not write \(script.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return line
        }
        return ". \(shellWord(script.path))\n"
    }

    private static func shellWord(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static var agentDirectory: URL {
        AberrantPaths().state.appending(path: "agent", directoryHint: .isDirectory)
    }

    /// The CLI bundled beside the app, so agents run the CLI that matches this build and not one earlier on PATH.
    private static let aberrantExecutable: String = {
        guard let cli = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "aberrant"),
              FileManager.default.isExecutableFile(atPath: cli.path) else { return "aberrant" }
        return cli.path
    }()
}
