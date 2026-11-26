import Foundation

public struct DocumentViewState: Equatable, Sendable {
    public var selection: NSRange
    public var scrollX: CGFloat
    public var scrollY: CGFloat

    public init(selection: NSRange = NSRange(location: 0, length: 0), scrollX: CGFloat = 0, scrollY: CGFloat = 0) {
        self.selection = selection
        self.scrollX = scrollX
        self.scrollY = scrollY
    }
}

/// Owns live file editors, evicting the least recently selected clean editor when more than three are live.
@MainActor
public final class DocumentPolicy<Editor: AnyObject> {
    private struct LiveEditor {
        let tab: TabID
        let editor: Editor
        var viewState: DocumentViewState
        var isDirty = false
    }

    private let cleanLimit = 3
    private var liveByRecency: [LiveEditor] = []
    private var stashed: [TabID: DocumentViewState] = [:]

    public init() {}

    public var liveTabIDs: Set<TabID> { Set(liveByRecency.map(\.tab)) }

    /// Reuses a live editor or creates one with the last view state. Keep no separate cache of returned editors.
    @discardableResult
    public func activate(_ tab: TabID, makeEditor: (DocumentViewState) -> Editor) -> Editor {
        let entry: LiveEditor
        if let index = liveByRecency.firstIndex(where: { $0.tab == tab }) {
            entry = liveByRecency.remove(at: index)
        } else {
            let state = stashed.removeValue(forKey: tab) ?? DocumentViewState()
            entry = LiveEditor(tab: tab, editor: makeEditor(state), viewState: state)
        }
        liveByRecency.append(entry)
        releaseExcessCleanEditor()
        return entry.editor
    }

    public func setDirty(_ isDirty: Bool, for tab: TabID) {
        guard let index = liveByRecency.firstIndex(where: { $0.tab == tab }) else { return }
        liveByRecency[index].isDirty = isDirty
        if !isDirty {
            releaseExcessCleanEditor()
        }
    }

    public func updateViewState(_ state: DocumentViewState, for tab: TabID) {
        guard let index = liveByRecency.firstIndex(where: { $0.tab == tab }) else { return }
        liveByRecency[index].viewState = state
    }

    public func close(_ tab: TabID) {
        liveByRecency.removeAll { $0.tab == tab }
        stashed.removeValue(forKey: tab)
    }

    private func releaseExcessCleanEditor() {
        guard liveByRecency.lazy.filter({ !$0.isDirty }).count > cleanLimit,
              let index = liveByRecency.firstIndex(where: { !$0.isDirty }) else { return }
        let released = liveByRecency.remove(at: index)
        stashed[released.tab] = released.viewState
    }
}
