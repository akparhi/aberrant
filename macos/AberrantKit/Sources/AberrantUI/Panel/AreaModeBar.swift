import AberrantCore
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
        SegmentRow {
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
        let text = (isSelected ? chrome.strongForeground : chrome.mutedForeground).swiftUIColor
        return HStack(spacing: 5) {
            option.mode.icon
                .resizable()
                .scaledToFit()
                .frame(width: 13, height: 13)
                .foregroundStyle((isSelected ? chrome.accent : chrome.faintForeground).swiftUIColor)
                .accessibilityHidden(true)
            Text(option.label)
                .textStyle(.control)
            if let count = option.count {
                Text(count)
                    .textStyle(.countBadge)
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .frame(height: 19)
                    .background(chrome.wash.swiftUIColor, in: .rect(cornerRadius: 4))
            }
        }
        .foregroundStyle(text)
        .fixedSize()
        .padding(.horizontal, 6)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 24, maxHeight: 24)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 5).fill(chrome.raised.swiftUIColor)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Lays segments out as the mocks do: equal widths when every segment fits its share, otherwise each
/// at its own width plus an equal part of what is left (Files 63, Changes 115, PRs 80 in a 266 pt control).
private struct SegmentRow: Layout {
    static let spacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let ideal = sizes.reduce(0) { $0 + $1.width } + Self.spacing * CGFloat(max(0, subviews.count - 1))
        return CGSize(width: proposal.width ?? ideal, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        let count = CGFloat(subviews.count)
        let available = bounds.width - Self.spacing * (count - 1)
        let share = available / count
        let widths = ideal.allSatisfy { $0 <= share }
            ? ideal.map { _ in share }
            : ideal.map { $0 + (available - ideal.reduce(0, +)) / count }
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + Self.spacing
        }
    }
}

enum PanelHeader {
    static let height: CGFloat = 38
    /// The collapse button's 22 pt plus its 12 pt margin and the 8 pt gap before the segmented control.
    static let trailingInset: CGFloat = 42
}

extension View {
    /// Lays the view out as an area's 38 pt header row, leaving room for the collapse button `RightPanelView` overlays.
    /// Every mode's header is this row alone, so switching modes moves nothing; a mode's own tools go in its content.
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

/// The lower area's header: Notes is its only mode, so a label stands where the segmented control would.
public struct NotesHeader: View {
    @Environment(\.chromeTheme) private var chrome

    public init() {}

    public var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "square.and.pencil")
                .resizable()
                .scaledToFit()
                .frame(width: 13, height: 13)
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
                .accessibilityHidden(true)
            Text("Notes")
                .textStyle(.control)
                .foregroundStyle(chrome.strongForeground.swiftUIColor)
            Spacer(minLength: 0)
        }
    }
}
