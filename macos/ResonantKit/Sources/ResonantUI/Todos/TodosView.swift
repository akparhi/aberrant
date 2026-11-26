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
            VStack(alignment: .leading, spacing: 8) {
                Text(sessionTitle).font(.callout.weight(.semibold))
                switch state {
                case .available(let list):
                    let completed = list.items.count { $0.status == .completed }
                    HStack {
                        Text(list.source.label)
                        Spacer(minLength: 4)
                        Text("\(completed) / \(list.items.count) done")
                    }
                    .font(.caption)
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    ProgressView(value: Double(completed), total: Double(max(1, list.items.count)))
                        .tint(chrome.accent.swiftUIColor)
                        .accessibilityLabel("Session todos completed")
                    ForEach(list.items) { todo in
                        row(todo)
                    }
                case .loading: message("Loading todos…")
                case .empty: message("No todos for this session.")
                case .unsupported: message("This session does not support todos.")
                case .unavailable: message("Todos are unavailable.")
                case .ambiguous: message("Could not identify this session’s todo list.")
                }
                ForEach(agentCalls) { call in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Agent · \(call.name)")
                            .font(.caption.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        ForEach(call.todos) { todo in
                            row(todo).padding(.leading, 12)
                        }
                    }
                    .accessibilityElement(children: .contain)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private func row(_ todo: TodoItem) -> some View {
        let (status, color): (String, ThemeColor) = switch todo.status {
        case .pending: ("Pending", chrome.mutedForeground)
        case .inProgress: ("In progress", chrome.accent)
        case .completed: ("Done", chrome.success)
        }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(todo.status == .inProgress ? todo.activeText ?? todo.text : todo.text)
                Spacer(minLength: 6)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(color.swiftUIColor)
            }
            if !todo.blockedBy.isEmpty {
                message("Blocked by \(todo.blockedBy.joined(separator: ", "))")
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(chrome.mutedForeground.swiftUIColor)
    }
}
