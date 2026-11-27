import AppKit
import Foundation
import AberrantCore
import SwiftUI

/// The content area for a project with no tabs: the project heading and one option per way to start a session.
public struct EmptyProjectView: View {
    public static let accessibilityID = "aberrant.empty-project"

    private let project: Project
    let options: [NewTabOption]
    private let onCommand: (AberrantCommand) -> Void
    @Environment(\.chromeTheme) private var chrome
    /// Starts on the first option, as the mock shows; hovering moves it like a menu.
    @State private var highlighted = 0

    public init(project: Project, launchers: [Launcher], shell: String, onCommand: @escaping (AberrantCommand) -> Void) {
        self.project = project
        self.options = NewTabOption.all(launchers: launchers, shell: shell)
        self.onCommand = onCommand
    }

    public var body: some View {
        VStack(spacing: 22) {
            heading
            VStack(spacing: 4) {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    NewTabOptionRow(option: option, isHighlighted: index == highlighted) { onCommand(option.command) }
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
        .background(NewTabKeys(handle: handle))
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
            Text("No sessions yet")
                .textStyle(.input)
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
        }
    }
}

extension EmptyProjectView {
    /// Arrows move the highlight, Return starts it, a bare option key starts that option.
    func handle(_ event: NSEvent) -> Bool {
        switch NewTabKey(event, options: options) {
        case .move(let step): highlighted = min(max(highlighted + step, 0), options.count - 1)
        case .pickHighlighted: onCommand(options[highlighted].command)
        case .pick(let option): onCommand(option.command)
        case .dismiss, nil: return false
        }
        return true
    }
}

