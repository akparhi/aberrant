import AppKit
import AberrantCore
import SwiftUI

/// ⌘T's popover: the new-tab options over the current tab, styled like the theme HUD (mock VUGT8, node OQ2PL).
/// It changes nothing until an option is picked, which adds that session's tab to `project`.
public struct NewTabPopover: View {
    public static let width: CGFloat = 360

    private let project: Project
    let options: [NewTabOption]
    private let dispatch: (WorkspaceCommand) -> Void
    private let onDismiss: () -> Void
    @Environment(\.chromeTheme) private var chrome
    @State private var highlighted = 0

    public init(project: Project, launchers: [Launcher], shell: String,
                dispatch: @escaping (WorkspaceCommand) -> Void, onDismiss: @escaping () -> Void) {
        self.project = project
        self.options = NewTabOption.all(launchers: launchers, shell: shell)
        self.dispatch = dispatch
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                NewTabOptionRow(option: option, isHighlighted: index == highlighted) { pick(option) }
                    .onHover { if $0 { highlighted = index } }
            }
        }
        .padding(6)
        .frame(width: Self.width)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(chrome.raised.swiftUIColor)
                .shadow(color: .black.opacity(0.6), radius: 20, y: 16)
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chrome.border.swiftUIColor, lineWidth: 1))
        .background(NewTabKeys(handle: handle))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.newTabPopover)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(chrome.accent.swiftUIColor)
                .accessibilityHidden(true)
            Text("New tab")
                .textStyle(.tooltipTitle)
                .foregroundStyle(chrome.strongForeground.swiftUIColor)
            Text(project.name)
                .textStyle(.caption)
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func pick(_ option: NewTabOption) {
        onDismiss()
        dispatch(.newTab(project.id, .terminal(TerminalSession(launcher: option.launcher)), id: TabID(rawValue: UUID())))
    }

    func handle(_ event: NSEvent) -> Bool {
        switch NewTabKey(event, options: options) {
        case .move(let step): highlighted = min(max(highlighted + step, 0), options.count - 1)
        case .pickHighlighted: pick(options[highlighted])
        case .pick(let option): pick(option)
        case .dismiss: onDismiss()
        case nil: return false
        }
        return true
    }
}

/// One way to start a session, as the empty project and the new-tab popover list it.
struct NewTabOption: Identifiable {
    /// Nil is the plain shell.
    let launcher: LauncherID?
    let label: String
    let detail: String
    let key: String?

    var id: String { command.id }
    var command: AberrantCommand { launcher.map(AberrantCommand.launch) ?? .newTerminal }

    /// Bare keys that pick an option while a list of them is on screen in the key window.
    private static let keys: [AberrantCommand: String] = [
        .launch(LauncherID(rawValue: "claude")): "c",
        .launch(LauncherID(rawValue: "codex")): "x",
        .newTerminal: "t",
    ]

    /// Each launcher with its program, then the login shell.
    static func all(launchers: [Launcher], shell: String) -> [NewTabOption] {
        launchers.map { launcher in
            let program = launcher.run.split(separator: " ").first.map(String.init) ?? launcher.run
            return NewTabOption(launcher: launcher.id, label: launcher.name, detail: program, key: keys[.launch(launcher.id)])
        } + [NewTabOption(launcher: nil, label: "Shell", detail: (shell as NSString).lastPathComponent, key: keys[.newTerminal])]
    }
}

/// What a bare key-down means to a list of new-tab options; nil leaves the event to the window.
enum NewTabKey {
    case move(Int)
    case pickHighlighted
    case pick(NewTabOption)
    case dismiss

    init?(_ event: NSEvent, options: [NewTabOption]) {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        switch event.keyCode {
        case 126: self = .move(-1)
        case 125: self = .move(1)
        case 36, 76: self = .pickHighlighted
        case 53: self = .dismiss
        default:
            let typed = event.charactersIgnoringModifiers?.lowercased()
            guard let option = options.first(where: { $0.key != nil && $0.key == typed }) else { return nil }
            self = .pick(option)
        }
    }
}

struct NewTabOptionRow: View {
    let option: NewTabOption
    let isHighlighted: Bool
    let action: () -> Void
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SessionIcon(launcher: option.launcher, squareSize: 16)
                    .frame(width: 30, height: 30)
                    .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label)
                        .textStyle(.option)
                        .foregroundStyle(chrome.strongForeground.swiftUIColor)
                    Text(option.detail)
                        .textStyle(.secondary)
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let key = option.key { chip(key.uppercased()) }
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            .background(isHighlighted ? chrome.selection.swiftUIColor : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.label)
        .accessibilityHint(option.detail)
    }

    private func chip(_ label: String) -> some View {
        Text(label)
            .textStyle(.captionAction)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(chrome.border.swiftUIColor, lineWidth: 1))
    }
}

// yagni: a window-wide local monitor; a first-responder view if the options ever share the window with key-hungry views.
/// Feeds key-down events to a list of new-tab options while it is in the key window and no text field is editing.
struct NewTabKeys: NSViewRepresentable {
    let handle: (NSEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.handle = handle
    }

    final class MonitorView: NSView {
        var handle: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.isKeyWindow,
                      !(window.firstResponder is NSText), self.handle?(event) == true else { return event }
                return nil
            }
        }
    }
}
