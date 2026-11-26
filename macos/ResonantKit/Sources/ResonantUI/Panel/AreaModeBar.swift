import ResonantCore
import SwiftUI

/// A mode an area's segmented control switches between, drawn with its own icon.
public protocol PanelMode: Hashable {
    @MainActor var icon: Image { get }
}

extension UpperMode: PanelMode {
    public var icon: Image {
        switch self {
        case .files: Image(systemName: "list.bullet.indent")
        case .changes: Image(systemName: "plusminus")
        case .pullRequests: IconLoader.image(named: "PullRequest/git-pull-request") ?? Image(systemName: "arrow.triangle.branch")
        }
    }
}

extension LowerMode: PanelMode {
    public var icon: Image {
        switch self {
        case .todos: Image(systemName: "checklist")
        case .notes: Image(systemName: "square.and.pencil")
        }
    }
}

/// An area's segmented control. Place it in the area's header row with `panelHeaderRow()`.
public struct AreaModeBar<Mode: PanelMode>: View {
    public typealias Option = (mode: Mode, label: String, count: String?)

    private let options: [Option]
    private let selection: Mode
    private let onSelect: ((Mode) -> Void)?
    @Environment(\.chromeTheme) private var chrome

    public init(options: [Option], selection: Mode, onSelect: ((Mode) -> Void)? = nil) {
        self.options = options
        self.selection = selection
        self.onSelect = onSelect
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.mode) { option in
                if let onSelect {
                    Button {
                        onSelect(option.mode)
                    } label: {
                        segment(option)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option.mode == selection ? .isSelected : [])
                } else {
                    segment(option)
                }
            }
        }
        .padding(2)
        .background(chrome.background.swiftUIColor, in: .rect(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7).strokeBorder(chrome.border.swiftUIColor)
                .allowsHitTesting(false)
        }
    }

    private func segment(_ option: Option) -> some View {
        let isSelected = option.mode == selection
        let text = (isSelected ? chrome.foreground : chrome.mutedForeground).swiftUIColor
        return HStack(spacing: 5) {
            option.mode.icon
                .resizable()
                .scaledToFit()
                .frame(width: 13, height: 13)
                .foregroundStyle((isSelected ? chrome.accent : chrome.mutedForeground).swiftUIColor)
                .accessibilityHidden(true)
            Text(option.label)
                .font(.system(size: 12, weight: .medium))
            if let count = option.count {
                Text(count)
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .frame(height: 15)
                    // yagni: theme-independent 5% white wash from the mocks; a chrome token once MP-01 names one.
                    .background(Color.white.opacity(0.05), in: .rect(cornerRadius: 4))
            }
        }
        .foregroundStyle(text)
        // Segments share the width equally; like the mocks, a label wider than its segment overflows rather than truncating.
        .fixedSize()
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 24, maxHeight: 24)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 5).fill(chrome.raised.swiftUIColor)
            }
        }
        .contentShape(Rectangle())
    }
}

enum PanelHeader {
    static let height: CGFloat = 38
    /// The collapse button's 22 pt plus its 12 pt margin and the 8 pt gap before the segmented control.
    static let trailingInset: CGFloat = 42
}

extension View {
    /// Lays the view out as an area's 38 pt header row, leaving room for the collapse button `RightPanelView` overlays.
    public func panelHeaderRow() -> some View {
        padding(.leading, 12)
            .padding(.trailing, PanelHeader.trailingInset)
            .frame(height: PanelHeader.height)
    }
}

extension AreaModeBar where Mode == UpperMode {
    public init(
        workspace: WorkspaceState, project: ProjectID, changedFileCount: Int?, onSelect: @escaping (UpperMode) -> Void
    ) {
        let modes = availableUpperModes(workspace, project)
        let sessionID = activeSession(workspace, project)
        let selected = workspace.panels[project]?.upper ?? .files
        let linkedCount: String? = if let sessionID,
                                      let tab = workspace.tabs[project]?.first(where: { $0.id == sessionID }),
                                      case .terminal(let session) = tab.content {
            String(session.pullRequests.count)
        } else {
            nil
        }
        let options: [Option] = modes.map { mode in
            switch mode {
            case .files: (mode, "Files", nil)
            case .changes: (mode, "Changes", changedFileCount.map { String($0) })
            case .pullRequests: (mode, "PRs", linkedCount)
            }
        }
        self.init(options: options, selection: modes.contains(selected) ? selected : .files, onSelect: onSelect)
    }
}

extension AreaModeBar where Mode == LowerMode {
    public init(selection: LowerMode, todos: TodoSourceState, onSelect: @escaping (LowerMode) -> Void) {
        let count: String?
        if case .available(let list) = todos {
            count = "\(list.items.count { $0.status != .pending }) / \(list.items.count)"
        } else {
            count = nil
        }
        self.init(options: [(.todos, "Todos", count), (.notes, "Notes", nil)], selection: selection, onSelect: onSelect)
    }
}
