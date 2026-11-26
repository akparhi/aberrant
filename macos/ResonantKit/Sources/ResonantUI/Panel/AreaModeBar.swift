import ResonantCore
import SwiftUI

public struct AreaModeBar<Mode: Hashable>: View {
    public typealias Option = (mode: Mode, label: String, count: String?)

    private let options: [Option]
    private let selection: Mode
    private let symbol: (Mode) -> String?
    private let onSelect: ((Mode) -> Void)?
    @Environment(\.chromeTheme) private var chrome

    public init(options: [Option], selection: Mode) {
        self.init(options: options, selection: selection, symbol: { _ in nil }, onSelect: nil)
    }

    private init(
        options: [Option], selection: Mode, symbol: @escaping (Mode) -> String?, onSelect: ((Mode) -> Void)?
    ) {
        self.options = options
        self.selection = selection
        self.symbol = symbol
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
        .background(chrome.surface.swiftUIColor, in: .rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(chrome.border.swiftUIColor)
                .allowsHitTesting(false)
        }
        .padding(6)
    }

    private func segment(_ option: Option) -> some View {
        let isSelected = option.mode == selection
        return HStack(spacing: 4) {
            if let icon = symbol(option.mode) {
                Image(systemName: icon)
                    .foregroundStyle((isSelected ? chrome.accent : chrome.mutedForeground).swiftUIColor)
                    .accessibilityHidden(true)
            }
            Text(option.label)
            if let count = option.count {
                Text(count)
                    .monospacedDigit()
                    .padding(.horizontal, 4)
                    .background(chrome.raised.swiftUIColor, in: .rect(cornerRadius: 3))
            }
        }
        .font(.caption)
        .foregroundStyle((isSelected ? chrome.foreground : chrome.mutedForeground).swiftUIColor)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 24)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 4).fill(chrome.selection.swiftUIColor)
            }
        }
        .contentShape(Rectangle())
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
        self.init(options: options, selection: modes.contains(selected) ? selected : .files, symbol: { mode in
            switch mode {
            case .files: "folder.fill"
            case .changes: "doc.on.doc.fill"
            case .pullRequests: "arrow.triangle.branch"
            }
        }, onSelect: onSelect)
    }
}

extension AreaModeBar where Mode == LowerMode {
    public init(selection: LowerMode, todos: TodoSourceState, onSelect: @escaping (LowerMode) -> Void) {
        let count: String?
        if case .available(let list) = todos {
            count = "\(list.items.count { $0.status == .completed }) / \(list.items.count)"
        } else {
            count = nil
        }
        self.init(options: [(.todos, "Todos", count), (.notes, "Notes", nil)], selection: selection, symbol: { mode in
            switch mode {
            case .todos: "checklist"
            case .notes: "square.and.pencil"
            }
        }, onSelect: onSelect)
    }
}
