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

        var id: String { command.id }
        var command: AberrantCommand { launcher.map(AberrantCommand.launch) ?? .newTerminal }
    }

    private let project: Project
    let options: [Option]
    private let onCommand: (AberrantCommand) -> Void
    @Environment(\.chromeTheme) private var chrome
    /// Starts on the first option, as the mock shows; hovering moves it like a menu.
    @State private var highlighted = 0

    public init(project: Project, launchers: [Launcher], shell: String, onCommand: @escaping (AberrantCommand) -> Void) {
        let cwd = Self.abbreviatedPath(project.cwd)
        let shellName = (shell as NSString).lastPathComponent
        self.project = project
        self.options = launchers.map { launcher in
            let program = launcher.run.split(separator: " ").first.map(String.init) ?? launcher.run
            return Option(launcher: launcher.id, label: launcher.name, detail: "\(program) in \(cwd)")
        } + [Option(launcher: nil, label: "Shell", detail: "\(shellName) in \(cwd)")]
        self.onCommand = onCommand
    }

    static func abbreviatedPath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(Self.accessibilityID)
    }

    private var heading: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill")
                    .resizable()
                    .frame(width: 15, height: 13)
                    .foregroundStyle((project.color.themeColor ?? chrome.accent).swiftUIColor)
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                Text(project.name)
                    // `.textStyle` sets an exact 29 pt line, which drops Inter 24 a point below the mock; the natural line does not.
                    .font(TextStyle.emptyTitle.font).tracking(TextStyle.emptyTitle.tracking)
                    .frame(height: TextStyle.emptyTitle.lineBox)
                    .foregroundStyle(chrome.strongForeground.swiftUIColor)
            }
            Text("\(Self.abbreviatedPath(project.cwd)) · no sessions yet")
                .textStyle(.input)
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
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
}
