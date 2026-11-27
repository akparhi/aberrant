import AberrantCore
import SwiftUI

public struct TabItemView: View {
    private let tab: AberrantCore.Tab
    private let isSelected: Bool
    private let decoration: Decoration
    private let onSelect: () -> Void
    private let onClose: () -> Void
    @Environment(\.chromeTheme) private var chrome
    @Environment(\.aberrantMenuItems) private var menuItems
    @State private var isHovered: Bool
    @FocusState private var closeIsFocused: Bool

    /// What the tab shows beyond its own model. The defaults draw the theme accent, no PR icon and plain tooltips.
    public struct Decoration {
        public var projectColor: ProjectColor?
        public var pullRequestState: PullRequestState?
        /// One-based place in the strip, which names the `selectTab` shortcut in the tooltip.
        public var position: Int?

        public init(projectColor: ProjectColor? = nil, pullRequestState: PullRequestState? = nil, position: Int? = nil) {
            self.projectColor = projectColor
            self.pullRequestState = pullRequestState
            self.position = position
        }
    }

    public init(
        tab: AberrantCore.Tab, isSelected: Bool, decoration: Decoration = Decoration(),
        onSelect: @escaping () -> Void, onClose: @escaping () -> Void
    ) {
        self.init(tab: tab, isSelected: isSelected, decoration: decoration, isHovered: false,
                  onSelect: onSelect, onClose: onClose)
    }

    init(tab: AberrantCore.Tab, isSelected: Bool, decoration: Decoration = Decoration(), isHovered: Bool,
         onSelect: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.tab = tab
        self.isSelected = isSelected
        self.decoration = decoration
        self.onSelect = onSelect
        self.onClose = onClose
        self._isHovered = State(initialValue: isHovered)
    }

    public var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                icon.accessibilityHidden(true)
                title
                Color.clear
                    .frame(width: Self.trailingSlotWidth, height: Self.trailingSlotWidth)
                    .overlay { indicator.opacity(showsClose ? 0 : 1) }
            }
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .foregroundStyle(labelColor.swiftUIColor)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityValue(accessibilityState)
        .accessibilityAction(named: "Close") { onClose() }
        .help(TabStripTooltip.text(tab.tabStripTitle, command: decoration.position.map(AberrantCommand.selectTab),
                                   menuItems: menuItems))
        .overlay(alignment: .trailing) { closeButton }
        .buttonStyle(.plain)
        .frame(height: TabStripView.rowHeight)
        .background(isSelected ? chrome.background.swiftUIColor : isHovered ? chrome.hover.swiftUIColor : Color.clear)
        .overlay(alignment: .top) {
            if isSelected {
                Rectangle().fill(indicatorColor.swiftUIColor)
                    .frame(height: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onHover { isHovered = $0 }
    }

    /// The close glyph or status indicator; reserved on every tab so selection and hover never move the strip.
    private static let trailingSlotWidth: CGFloat = 13
    /// The trailing slot and the 12 pt of tab padding after it.
    private static let closeWidth: CGFloat = trailingSlotWidth + 12

    /// The label sized to the wider, selected weight so selecting a tab does not widen it.
    private var title: some View {
        let label = { (style: TextStyle) in
            Text(tab.tabStripTitle).textStyle(style).italic(tab.isPreview).lineLimit(1)
        }
        return label(.tabActive).hidden()
            .overlay(alignment: .leading) { label(isSelected ? .tabActive : .tab) }
    }

    /// The mock (fbqYM) shows the close button on the active and the hovered tab only; it shares the status slot.
    private var showsClose: Bool {
        isHovered || closeIsFocused || (isSelected && !tab.hasUnsavedEdits)
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
                .frame(width: 13, height: 13)
                .padding(.trailing, 12)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .frame(width: Self.closeWidth, alignment: .leading)
        .opacity(showsClose ? 1 : 0)
        .focused($closeIsFocused)
        .accessibilityLabel("Close \(tab.tabStripTitle)")
        .help(TabStripTooltip.text("Close tab", command: isSelected ? .closeTab : nil, menuItems: menuItems))
    }

    @ViewBuilder private var indicator: some View {
        if tab.hasUnsavedEdits {
            Circle().fill(chrome.mutedForeground.swiftUIColor)
                .frame(width: 7, height: 7)
                .frame(width: 13, height: 13)
        } else if status != .idle {
            StatusIndicatorView(status: status, size: 12).accessibilityHidden(true)
        }
    }

    private var status: AgentStatus {
        projectStatus([tab])
    }

    private var labelColor: ThemeColor {
        if isSelected { return chrome.strongForeground }
        return isHovered || status == .needsInput ? chrome.foreground : chrome.mutedForeground
    }

    private var indicatorColor: ThemeColor {
        decoration.projectColor?.themeColor ?? chrome.accent
    }

    private var accessibilityState: String {
        if tab.hasUnsavedEdits { return "Unsaved changes" }
        if tab.isPreview { return "Preview" }
        switch status {
        case .idle: return ""
        case .working: return "Working"
        case .needsInput: return "Needs input"
        }
    }

    @ViewBuilder private var icon: some View {
        switch tab.content {
        case .terminal(let session):
            SessionIcon(launcher: session.launcher).frame(width: session.launcher.glyphWidth)
        case .file:
            ChromeIcon(.file)
                .font(.system(size: 12))
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .frame(width: 14, height: 14)
        case .diff:
            ChromeIcon(.diff)
        case .pullRequest:
            decoration.pullRequestState.map { PRStateIcon(state: $0, size: 13) }
        }
    }
}

extension LauncherID? {
    /// The mock draws Claude's mark 16 pt wide and every other session glyph 14 pt (fbqYM, z7betm).
    var glyphWidth: CGFloat {
        self?.rawValue == "claude" ? 16 : 14
    }
}

extension AberrantCore.Tab {
    var tabStripTitle: String {
        switch content {
        case .terminal(let session):
            titleOverride ?? session.launcher?.rawValue ?? "zsh"
        case .file(let path), .diff(let path, _):
            titleOverride ?? String(path.rawValue.split(separator: "/").last ?? "")
        case .pullRequest(let ref):
            titleOverride.map { "#\(ref.number) · \($0)" } ?? "#\(ref.number)"
        }
    }
}
