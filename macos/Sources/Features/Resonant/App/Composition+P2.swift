import Foundation
import os
import ResonantCore

extension Composition {
    private static let launchLogger = Logger(subsystem: "resonant", category: "launch")

    /// Wires notifications and writes the launch files that agent launchers point at. Status, hooks and the theme
    /// switcher are wired in the composition itself.
    func wireP2() {
        let recorder = tokens.harnessEnabled ? RecordedNotificationDelivery() : nil
        notificationRecorder = recorder
        let delivery = recorder ?? SystemNotificationDelivery()
        let notifications = Notifications(store: store, delivery: delivery) { [controller] in controller.window }
        effectObservers.append(notifications.observe)

        let directory = ResonantPaths().state.appending(path: "agent", directoryHint: .isDirectory)
        do {
            launchFiles = try AgentLaunchFiles.write(to: directory, resonantExecutable: Self.resonantExecutable)
        } catch {
            Self.launchLogger.error("Could not write the agent launch files: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A terminal tab opens in its project's directory. A new tab also runs its launcher, typed into the login shell
    /// so the tab outlives the agent, or as the surface's command in exec mode. A restored tab types nothing.
    func surfaceConfiguration(for tab: ResonantCore.Tab, runsLauncher: Bool) -> Ghostty.SurfaceConfiguration {
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = store.state.projects.first { $0.id == tab.project }?.cwd.path
        guard runsLauncher, case .terminal(let session) = tab.content, let id = session.launcher,
              let launcher = store.config.launchers.first(where: { $0.id == id }) else { return config }
        let command = if let launchFiles {
            LauncherTemplate.expand(launcher, launchFiles: launchFiles, resonantExecutable: Self.resonantExecutable)
        } else {
            launcher.run.replacing(/\{(?:claude|codex)\.flags\}/, with: "")
        }
        switch launcher.mode {
        case .initialInput: config.initialInput = command + "\n"
        case .exec: config.command = command
        }
        return config
    }

    /// The CLI bundled beside the app, so agents run the CLI that matches this build and not one earlier on PATH.
    private static let resonantExecutable: String = {
        guard let cli = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "resonant"),
              FileManager.default.isExecutableFile(atPath: cli.path) else { return "resonant" }
        return cli.path
    }()
}
