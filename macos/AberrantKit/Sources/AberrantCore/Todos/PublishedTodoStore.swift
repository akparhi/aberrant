public actor PublishedTodoStore {
    public enum UpdateError: Error, Equatable {
        case unknownItem(String)
        case textTooLong
    }

    private var lists: [TabID: TodoList] = [:]

    public init() {}

    public func list(for tabID: TabID) -> TodoList? {
        lists[tabID]
    }

    @discardableResult
    public func replace(_ payload: PublishedTodos, for tabID: TabID) throws(PublishedTodos.ValidationError) -> TodoList {
        try payload.validate()

        let explicitIDs = Set(payload.items.compactMap(\.id))
        var nextID = 0
        let items = payload.items.map { item in
            let id: String
            if let explicitID = item.id {
                id = explicitID
            } else {
                repeat {
                    nextID += 1
                } while explicitIDs.contains("published-\(nextID)")
                id = "published-\(nextID)"
            }
            return TodoItem(
                id: id, text: item.text, activeText: item.activeText,
                status: item.status, parentID: item.parentID
            )
        }
        let list = TodoList(source: .published, items: items)
        lists[tabID] = list
        return list
    }

    @discardableResult
    public func update(
        id: String, for tabID: TabID, status: TodoStatus? = nil, text: String? = nil
    ) throws(UpdateError) -> TodoList {
        guard var items = lists[tabID]?.items, let index = items.firstIndex(where: { $0.id == id }) else {
            throw .unknownItem(id)
        }
        let item = items[index]
        let updatedText = text ?? item.text
        guard updatedText.count <= PublishedTodos.maxTextLength else { throw .textTooLong }

        items[index] = TodoItem(
            id: item.id, text: updatedText, activeText: item.activeText,
            status: status ?? item.status, parentID: item.parentID
        )
        let list = TodoList(source: .published, items: items)
        lists[tabID] = list
        return list
    }

    public func tabClosed(_ tabID: TabID) {
        lists.removeValue(forKey: tabID)
    }

    public func agentEvent(_ event: AgentEvent, for tabID: TabID) {
        if case .cleared = event {
            lists.removeValue(forKey: tabID)
        }
    }
}
