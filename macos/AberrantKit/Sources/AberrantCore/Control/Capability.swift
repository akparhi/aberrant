public enum Capability: String, Codable, CaseIterable, Sendable {
    case tab
    case harness
}

public enum ControlScope: Equatable, Sendable {
    case none
    case tab(TabID)
    case harness

    public var capability: Capability? {
        switch self {
        case .none: nil
        case .tab: .tab
        case .harness: .harness
        }
    }
}
