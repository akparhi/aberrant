import AberrantCore

@MainActor
protocol TabContentHost {
    /// Materializes a tab without selecting it.
    func create(_ tab: Tab)

    /// Selects a materialized tab and hides the previous one.
    func show(_ tab: TabID)

    /// Hides the tab without ending its session.
    func hide(_ tab: TabID)

    /// Removes the tab and releases its content, subject to the host's undo lifetime.
    func discard(_ tab: TabID)

    /// Returns all terminal surfaces for the tab, even when hidden. Non-terminal tabs have none.
    func surfaces(of tab: TabID) -> [Ghostty.SurfaceView]
}
