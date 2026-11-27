import AppKit
import Foundation
import AberrantCore
import SwiftUI

/// The content area for a project with no tabs: the project heading and one option per way to start a session.
public struct EmptyProjectView: View {
    public static let accessibilityID = "aberrant.empty-project"

    struct Option: Identifiable {
        /// Nil is the plain shell.
        let launcher: LauncherID?
        let label: String
        let detail: String
        let key: String?

        var id: String { command.id }
        var command: AberrantCommand { launcher.map(AberrantCommand.launch) ?? .newTerminal }
    }

    private let project: Project
    let options: [Option]
    private let onCommand: (AberrantCommand) -> Void
    private let subtitle: String?
    private let onClose: (() -> Void)?
    @Environment(\.chromeTheme) private var chrome
    /// Starts on the first option, as the mock shows; hovering moves it like a menu.
    @State private var highlighted = 0

    /// Bare keys that pick an option while the chooser is on screen in the key window.
    public static let defaultKeys: [AberrantCommand: String] = [
        .launch(LauncherID(rawValue: "claude")): "c",
        .launch(LauncherID(rawValue: "codex")): "x",
        .newTerminal: "t",
    ]

    public init(project: Project, launchers: [Launcher], shell: String, subtitle: String? = "No sessions yet",
                keys: [AberrantCommand: String] = defaultKeys, onClose: (() -> Void)? = nil,
                onCommand: @escaping (AberrantCommand) -> Void) {
        self.subtitle = subtitle
        self.onClose = onClose
        let shellName = (shell as NSString).lastPathComponent
        self.project = project
        self.options = launchers.map { launcher in
            let program = launcher.run.split(separator: " ").first.map(String.init) ?? launcher.run
            return Option(launcher: launcher.id, label: launcher.name, detail: program, key: keys[.launch(launcher.id)])
        } + [Option(launcher: nil, label: "Shell", detail: shellName, key: keys[.newTerminal])]
        self.onCommand = onCommand
    }

    public var body: some View {
        VStack(spacing: 22) {
            heading
            VStack(spacing: 4) {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    row(option, isHighlighted: index == highlighted)
                        .onHover { if $0 { highlighted = index } }
                }
            }
            .padding(6)
            .frame(width: 340)
            .background(chrome.surface.swiftUIColor, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chrome.border.swiftUIColor))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(chrome.background.swiftUIColor)
        .background(ChooserKeys(handle: handle))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(Self.accessibilityID)
    }

    private var heading: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill")
                    .resizable()
                    .frame(width: 22, height: 19)
                    .foregroundStyle((project.color.themeColor ?? chrome.accent).swiftUIColor)
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                Text(project.name)
                    // `.textStyle` sets an exact 29 pt line, which drops Inter 24 a point below the mock; the natural line does not.
                    .font(TextStyle.emptyTitle.font).tracking(TextStyle.emptyTitle.tracking)
                    .frame(height: TextStyle.emptyTitle.lineBox)
                    .foregroundStyle(chrome.strongForeground.swiftUIColor)
            }
            if let subtitle {
                Text(subtitle)
                    .textStyle(.input)
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
            }
        }
    }

    private func row(_ option: Option, isHighlighted: Bool) -> some View {
        Button {
            onCommand(option.command)
        } label: {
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

extension EmptyProjectView {
    /// Arrows move the highlight, Return starts it, a bare option key starts that option, Esc closes a closable chooser.
    func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch event.keyCode {
        case 126: highlighted = max(highlighted - 1, 0)
        case 125: highlighted = min(highlighted + 1, options.count - 1)
        case 36, 76: onCommand(options[highlighted].command)
        case 53:
            guard let onClose else { return false }
            onClose()
        default:
            let typed = event.charactersIgnoringModifiers?.lowercased()
            guard let option = options.first(where: { $0.key != nil && $0.key == typed }) else { return false }
            onCommand(option.command)
        }
        return true
    }
}

// yagni: a window-wide local monitor; a first-responder view if the chooser ever shares the window with key-hungry views.
/// Feeds key-down events to the chooser while it is in the key window and no text field is editing.
private struct ChooserKeys: NSViewRepresentable {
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
