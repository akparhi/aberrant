/// Picks the one todo source a tab shows: published first, then Claude, then Codex.
/// A source with an empty list falls through. When nothing has items, the most
/// informative non-list state wins, so the pane can say why it is blank.
public struct TodoSourceSelector: Equatable, Sendable {
    public var published: TodoSourceState
    public var claude: TodoSourceState
    public var codex: TodoSourceState

    public init(
        published: TodoSourceState = .unavailable,
        claude: TodoSourceState = .unavailable,
        codex: TodoSourceState = .unavailable
    ) {
        self.published = published
        self.claude = claude
        self.codex = codex
    }

    /// An `.available` result carries the list whose `source.label` is the caption.
    public func select() -> TodoSourceState {
        let ordered = [published, claude, codex]
        for case .available(let list) in ordered where !list.items.isEmpty {
            return .available(list)
        }
        let fallbacks: [TodoSourceState] = [.loading, .ambiguous, .unsupported, .empty]
        if let state = fallbacks.first(where: ordered.contains) { return state }
        if ordered.contains(where: { if case .available = $0 { true } else { false } }) { return .empty }
        return .unavailable
    }
}
