public struct PublishedTodos: Codable, Equatable, Sendable {
    public static let maxItems = 200
    public static let maxTextLength = 500

    public struct Item: Codable, Equatable, Sendable {
        public let id: String?
        public let text: String
        public let activeText: String?
        public let status: TodoStatus
        public let parentID: String?

        enum CodingKeys: String, CodingKey {
            case id, text, status
            case activeText = "active_text"
            case parentID = "parent_id"
        }

        public init(
            id: String? = nil,
            text: String,
            activeText: String? = nil,
            status: TodoStatus,
            parentID: String? = nil
        ) {
            self.id = id
            self.text = text
            self.activeText = activeText
            self.status = status
            self.parentID = parentID
        }
    }

    public enum ValidationError: Error, Equatable {
        case tooManyItems
        case textTooLong
        case duplicateID(String)
        case unknownParent(String)
    }

    public let items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    public func validate() throws(ValidationError) {
        guard items.count <= Self.maxItems else { throw .tooManyItems }

        var ids = Set<String>()
        for item in items {
            guard item.text.count <= Self.maxTextLength else { throw .textTooLong }
            if let id = item.id, !ids.insert(id).inserted {
                throw .duplicateID(id)
            }
        }
        for parentID in items.compactMap(\.parentID) where !ids.contains(parentID) {
            throw .unknownParent(parentID)
        }
    }
}
