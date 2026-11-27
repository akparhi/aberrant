import AppKit
import AberrantCore

/// Asks before the workspace window closes, the app quits, or a config reload drops tabs, whenever the close plan
/// finds a live process or an unsaved document in any tab, hidden ones included (D37).
@MainActor
final class CloseController: WindowCloseGate {
    private unowned let controller: AberrantWindowController
    private let state: () -> WorkspaceState
    private var alert: NSAlert?
    private var askingReload = false
    private var newerReload: AberrantConfig?
    private var cancelledReload: AberrantConfig?

    init(controller: AberrantWindowController, state: @escaping () -> WorkspaceState) {
        self.controller = controller
        self.state = state
    }

    func shouldClose(_ window: NSWindow, stock: () -> Bool) -> Bool {
        let plan = plan(.window)
        guard plan.decision != .close else { return stock() }
        confirm(plan, message: "Close Aberrant?", action: "Close") { [weak window] confirmed in
            if confirmed { window?.close() }
        }
        return false
    }

    /// Nil lets Ghostty's own check run for its stock windows. Confirming here quits without asking them too.
    func shouldTerminate() -> NSApplication.TerminateReply? {
        let plan = plan(.quit)
        guard plan.decision != .close else { return nil }
        confirm(plan, message: "Quit Aberrant?", action: "Quit") { confirmed in
            NSApp.reply(toApplicationShouldTerminate: confirmed)
        }
        return .terminateLater
    }

    /// Applies `config` at once when the projects it removes hold nothing at risk. Otherwise asks first, and on
    /// cancel applies it with those projects kept, so their tabs survive. A reload that arrives during the prompt
    /// waits for the answer and then runs, so the newest file wins.
    func reload(_ config: AberrantConfig, apply: @escaping (AberrantConfig) -> Void) {
        if askingReload {
            newerReload = config
            return
        }
        // The watcher can report one save twice; the user already kept those projects for this file.
        guard config != cancelledReload else { return }
        let state = state()
        let kept = Set(config.projects.map(\.id))
        let dropped = state.projects.filter { !kept.contains($0.id) }.flatMap { state.tabs[$0.id, default: []] }
        let plan = plan(.tabs(Set(dropped.map(\.id))), in: state)
        guard plan.decision != .close else { return apply(config) }
        askingReload = true
        confirm(plan, message: "Remove projects from Aberrant?", action: "Remove") { [weak self] confirmed in
            guard let self else { return }
            askingReload = false
            if confirmed {
                cancelledReload = nil
                apply(config)
            } else {
                cancelledReload = config
                let held = Set(plan.groups.map(\.project))
                var keeping = config
                keeping.projects += state.projects.filter { held.contains($0.id) }
                apply(keeping)
            }
            if let newer = newerReload {
                newerReload = nil
                reload(newer, apply: apply)
            }
        }
    }

    private func plan(_ scope: CloseScope, in state: WorkspaceState? = nil) -> ClosePlan {
        let state = state ?? self.state()
        // yagni: saves are synchronous until the editor lands; it passes its in-flight saves here.
        return closePlan(state, closing: scope, facts: LiveFacts(liveProcessTabs: liveProcessTabs))
    }

    private var liveProcessTabs: Set<TabID> {
        let host = controller.host
        return host.materializedTabs.filter { tab in host.surfaces(of: tab).contains { $0.needsConfirmQuit } }
    }

    /// Shows one sheet at a time on the workspace window; a request while one is up is declined.
    private func confirm(_ plan: ClosePlan, message: String, action: String, completion: @escaping (Bool) -> Void) {
        guard alert == nil, let window = controller.window else { return completion(false) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = Self.summary(plan, projects: state().projects)
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Cancel")
        self.alert = alert
        if !window.isVisible { controller.showWindow(nil) }
        alert.beginSheetModal(for: window) { [weak self] response in
            self?.alert = nil
            completion(response == .alertFirstButtonReturn)
        }
    }

    /// One line per project, such as "api: 1 running process, 2 unsaved documents".
    private static func summary(_ plan: ClosePlan, projects: [Project]) -> String {
        let names = Dictionary(projects.map { ($0.id, $0.name) }) { first, _ in first }
        let lines = plan.groups.map { group in
            let count = { (reason: ClosePlan.Reason) in group.tabs.filter { $0.reasons.contains(reason) }.count }
            let parts = [
                (count(.liveProcess), "running process", "running processes"),
                (count(.unsavedEdits), "unsaved document", "unsaved documents"),
                (count(.pendingSave), "save in progress", "saves in progress"),
            ].filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
            return "\(names[group.project] ?? group.project.rawValue): \(parts.joined(separator: ", "))"
        }
        return lines.joined(separator: "\n") + "\n\nRunning processes will be killed and unsaved changes lost."
    }
}

extension CloseController {
    /// Harness actions: click the close button, quit, list live tabs, read and answer the open prompt, and type
    /// into a tab.
    func debugPerform(action: String, target: String) -> JSONRPC.Value? {
        switch action {
        case "click-close":
            controller.window?.standardWindowButton(.closeButton)?.performClick(nil)
            return promptState
        case "quit":
            // A run-loop timer, not a main-queue block: the wait for the quit answer would hold the serial main queue.
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
            return .null
        case "live-tabs":
            return .array(liveProcessTabs.map { .string($0.rawValue.uuidString) })
        case "close-prompt":
            return promptState
        case "answer-close-prompt":
            guard let alert, let index = ["confirm", "cancel"].firstIndex(of: target) else { return .null }
            let button = alert.buttons[index]
            // Async, because the sheet's dismissal runs a nested run loop that would hold this reply past its deadline.
            DispatchQueue.main.async { button.performClick(nil) }
            return .null
        case "type":
            guard let split = target.firstIndex(of: ":"),
                  let id = UUID(uuidString: String(target[..<split])),
                  let surface = controller.host.surfaces(of: TabID(rawValue: id)).first else { return .bool(false) }
            let text = String(target[target.index(after: split)...])
            return .bool(surface.surfaceModel?.perform(action: "text:\(text)") ?? false)
        default:
            return nil
        }
    }

    private var promptState: JSONRPC.Value {
        guard let alert else { return .null }
        return .object(["message": .string(alert.messageText), "detail": .string(alert.informativeText)])
    }
}
