import AberrantCore
import SwiftUI

public struct TodosView: View {
    public struct AgentCall: Identifiable {
        public let id: String
        public let name: String
        /// The parent todo the agent ran under; its row sits below that todo, or after the list when nil.
        public let todoID: String?
        public let todos: [TodoItem]

        public init(id: String, name: String, todoID: String? = nil, todos: [TodoItem]) {
            self.id = id
            self.name = name
            self.todoID = todoID
            self.todos = todos
        }
    }

    @Environment(\.chromeTheme) private var chrome
    private let sessionTitle: String
    private let launcher: LauncherID?
    private let state: TodoSourceState
    private let agentCalls: [AgentCall]

    /// `launcher` is the session's agent; the caption dot takes its brand colour whatever source published the list.
    public init(sessionTitle: String, launcher: LauncherID? = nil, state: TodoSourceState, agentCalls: [AgentCall] = []) {
        self.sessionTitle = sessionTitle
        self.launcher = launcher
        self.state = state
        self.agentCalls = agentCalls
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch state {
                case .available(let list) where !list.items.isEmpty:
                    let done = list.items.count { $0.status == .completed }
                    let active = list.items.count { $0.status == .inProgress }
                    caption(source: list.source, count: "\(done + active) / \(list.items.count)")
                    progress(done: done, active: active, total: list.items.count)
                        .padding(.top, 12)
                    todoList(list.items)
                        .padding(.top, 12)
                case .available(let list):
                    caption(source: list.source, count: nil)
                    emptyMessage("No todos for this session.")
                case .empty:
                    caption(source: nil, count: nil)
                    emptyMessage("No todos for this session.")
                case .loading:
                    caption(source: nil, count: nil)
                    emptyMessage("Loading todos…")
                case .unsupported:
                    caption(source: nil, count: nil)
                    emptyMessage("Todos aren’t supported for this agent version.")
                case .unavailable:
                    caption(source: nil, count: nil)
                    emptyMessage("Todos are unavailable for this session.")
                case .ambiguous:
                    caption(source: nil, count: nil)
                    emptyMessage("Could not identify this session’s todo list.")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private func todoList(_ items: [TodoItem]) -> some View {
        let itemIDs = Set(items.map(\.id))
        let orphans = agentCalls.filter { $0.todoID.map { !itemIDs.contains($0) } ?? true }
        return VStack(alignment: .leading, spacing: 1) {
            ForEach(items) { todo in
                TodoRow(todo: todo)
                let calls = agentCalls.filter { $0.todoID == todo.id }
                if !calls.isEmpty { SubagentsRow(calls: calls) }
            }
            if !orphans.isEmpty { SubagentsRow(calls: orphans) }
        }
    }

    private func caption(source: TodoList.Source?, count: String?) -> some View {
        HStack(spacing: 6) {
            sourceDot(source)
            Text(sessionTitle)
                .textStyle(.detailMedium)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if source == .published {
                Text(TodoList.Source.published.label)
                    .textStyle(.detail)
                    .lineLimit(1)
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
            Spacer(minLength: 6)
            if let count {
                Text(count)
                    .textStyle(.detailStrong)
                    .monospacedDigit()
                    .accessibilityHidden(true)
            }
        }
        .frame(height: 16)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
    }

    @ViewBuilder
    private func sourceDot(_ source: TodoList.Source?) -> some View {
        switch launcher?.rawValue ?? source.flatMap(\.agent) {
        case "claude":
            Circle().fill(ThemeColor(hex: 0xD97757).swiftUIColor).frame(width: 7, height: 7)
        case "codex":
            Circle().fill(LinearGradient(
                colors: [0xB1A7FF, 0x7A9DFF, 0x3941FF].map { ThemeColor(hex: $0).swiftUIColor },
                startPoint: .top, endPoint: .bottom
            )).frame(width: 7, height: 7)
        default:
            Circle().fill(chrome.mutedForeground.swiftUIColor).frame(width: 7, height: 7)
        }
    }

    private func progress(done: Int, active: Int, total: Int) -> some View {
        GeometryReader { geometry in
            let spacing = min(3, geometry.size.width / (2 * CGFloat(total)))
            HStack(spacing: spacing) {
                ForEach(0..<total, id: \.self) { index in
                    Capsule().fill(progressColor(for: index, done: done, active: active).swiftUIColor)
                }
            }
        }
        .frame(height: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Session todo progress")
        .accessibilityValue("\(done) done, \(active) in progress, \(total) total")
    }

    private func progressColor(for index: Int, done: Int, active: Int) -> ThemeColor {
        if index < done { return chrome.success }
        if index < done + active { return chrome.accent }
        return chrome.raised
    }

    private func emptyMessage(_ message: String) -> some View {
        Text(message)
            .textStyle(.body)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .padding(.top, 12)
    }
}

private struct SubagentsRow: View {
    let calls: [TodosView.AgentCall]
    @Environment(\.chromeTheme) private var chrome
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Caret()
                        .fill(chrome.faintForeground.swiftUIColor)
                        .frame(width: 3.5, height: 7)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 10, height: 10)
                    Text(calls.count == 1 ? "1 subagent" : "\(calls.count) subagents")
                        .textStyle(.detailMedium)
                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    Text(calls.map(\.name).joined(separator: " · "))
                        .textStyle(.detail)
                        .lineLimit(1)
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                }
                .frame(height: 13)
                .padding(.top, 2)
                .padding(.bottom, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
            if expanded {
                ForEach(calls) { call in
                    Text(call.name)
                        .textStyle(.detailMedium)
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                        .frame(height: 13)
                        .padding(.top, 2)
                        .padding(.leading, 16)
                    ForEach(call.todos) { todo in
                        TodoRow(todo: todo)
                    }
                    .padding(.leading, 16)
                }
            }
        }
        .padding(.leading, 22)
    }
}

private struct TodoRow: View {
    let todo: TodoItem
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            statusIcon
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("#\(todo.id)")
                        .textStyle(.monoCaption)
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                    Text(todo.status == .inProgress ? todo.activeText ?? todo.text : todo.text)
                        .textStyle(todo.status == .inProgress ? .bodyStrong : .body)
                        .foregroundStyle(titleColor.swiftUIColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 15)
                if !todo.blockedBy.isEmpty {
                    let blockers = todo.blockedBy.map { "#\($0)" }.joined(separator: ", ")
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .resizable()
                            .frame(width: 7, height: 7.5)
                            .padding(.top, 0.5)
                            .frame(width: 10, height: 10, alignment: .top)
                            .foregroundStyle(chrome.attention.swiftUIColor)
                        Text("blocked by \(blockers)")
                            .textStyle(.caption)
                            .foregroundStyle(chrome.faintForeground.swiftUIColor)
                    }
                    .frame(height: 13)
                }
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityValue(statusLabel)
    }

    private var titleColor: ThemeColor {
        switch todo.status {
        case .completed: chrome.faintForeground
        case .inProgress: chrome.strongForeground
        case .pending: chrome.foreground
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch todo.status {
        case .pending:
            Circle()
                .fill(chrome.background.swiftUIColor)
                .overlay(Circle().stroke(chrome.faintForeground.swiftUIColor, lineWidth: 1.5))
                .frame(width: 13, height: 13)
        case .inProgress:
            StatusIndicatorView(status: .working, size: 12)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .resizable()
                .frame(width: 12, height: 12)
                .frame(width: 14, height: 14)
                .foregroundStyle(chrome.success.swiftUIColor)
        }
    }

    private var statusLabel: Text {
        switch todo.status {
        case .pending: Text(todo.blockedBy.isEmpty ? "Pending" : "Blocked")
        case .inProgress: Text("In progress")
        case .completed: Text("Done")
        }
    }
}

/// Right-pointing disclosure triangle, narrower than SF Symbols' `arrowtriangle.right.fill` to match the mock.
private struct Caret: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

private extension TodoList.Source {
    /// The launcher whose brand a file adapter's list implies; a published list names no agent.
    var agent: String? {
        switch self {
        case .claude: "claude"
        case .codex: "codex"
        case .published: nil
        }
    }
}
