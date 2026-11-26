public enum Effect: Equatable, Sendable {
    case materialize(TabID)
    case discard(TabID)
    case show(TabID)
    case hide(TabID)
    case confirmDiscardEdits(TabID)
    case applyTheme(ThemePair)
    case notify(TabID, title: String, body: String)
    case persist
}
