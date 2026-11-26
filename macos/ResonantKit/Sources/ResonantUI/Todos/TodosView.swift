import ResonantCore
import SwiftUI

public struct TodosView: View {
    public struct AgentCall: Identifiable {
        public let id: String
        public let name: String
        public let todos: [TodoItem]

        public init(id: String, name: String, todos: [TodoItem]) {
            self.id = id
            self.name = name
            self.todos = todos
        }
    }

    @Environment(\.chromeTheme) private var chrome
    private let sessionTitle: String
    private let state: TodoSourceState
    private let agentCalls: [AgentCall]

    public init(sessionTitle: String, state: TodoSourceState, agentCalls: [AgentCall] = []) {
        self.sessionTitle = sessionTitle
        self.state = state
        self.agentCalls = agentCalls
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                switch state {
                case .available(let list) where !list.items.isEmpty:
                    let done = list.items.count { $0.status == .completed }
                    let active = list.items.count { $0.status == .inProgress }
                    caption(source: list.source, count: "\(done + active) / \(list.items.count)")
                    progress(done: done, active: active, total: list.items.count)
                        .padding(.vertical, 5)
                    ForEach(list.items) { todo in
                        TodoRow(todo: todo)
                    }
                case .available, .empty:
                    emptyState("No todos for this session.")
                case .loading:
                    emptyState("Loading todos…")
                case .unsupported:
                    emptyState("Todos aren’t supported for this agent version.")
                case .unavailable:
                    emptyState("Todos are unavailable for this session.")
                case .ambiguous:
                    emptyState("Could not identify this session’s todo list.")
                }
                ForEach(agentCalls) { call in
                    AgentTodoGroup(call: call)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private func caption(source: TodoList.Source, count: String) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sessionTitle).accessibilityAddTraits(.isHeader)
                Text(source.label)
            }
            Spacer(minLength: 8)
            Text(count)
                .monospacedDigit()
                .accessibilityHidden(true)
        }
        .font(.caption)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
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

    private func emptyState(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(sessionTitle).accessibilityAddTraits(.isHeader)
            Text(message).foregroundStyle(chrome.mutedForeground.swiftUIColor)
        }
        .font(.caption)
    }
}

private struct AgentTodoGroup: View {
    let call: TodosView.AgentCall
    @Environment(\.chromeTheme) private var chrome
    @State private var expanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(call.todos) { todo in
                    TodoRow(todo: todo)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 5)
        } label: {
            Text("Agent · \(call.name)")
                .font(.caption.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
        }
        .tint(chrome.mutedForeground.swiftUIColor)
        .padding(.leading, 16)
        .padding(.top, 4)
    }
}

private struct TodoRow: View {
    let todo: TodoItem
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            statusIcon
                .frame(width: 12, height: 14)
                .accessibilityHidden(true)
            Text("#\(todo.id)")
                .font(.caption2.monospacedDigit())
                .lineLimit(1)
                .frame(maxWidth: 52, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(todo.status == .inProgress ? todo.activeText ?? todo.text : todo.text)
                    .font(.caption.weight(todo.status == .inProgress ? .semibold : .regular))
                    .foregroundStyle((todo.status == .completed ? chrome.mutedForeground : chrome.foreground).swiftUIColor)
                    .fixedSize(horizontal: false, vertical: true)
                if !todo.blockedBy.isEmpty {
                    let blockers = todo.blockedBy.map { "#\($0)" }.joined(separator: ", ")
                    Label {
                        Text("Blocked by \(blockers)")
                            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    } icon: {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(chrome.attention.swiftUIColor)
                    }
                    .font(.caption2)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(statusLabel)
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch todo.status {
        case .pending:
            Image(systemName: "circle").foregroundStyle(chrome.mutedForeground.swiftUIColor)
        case .inProgress:
            StatusIndicatorView(status: .working, size: 12)
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(chrome.success.swiftUIColor)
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
