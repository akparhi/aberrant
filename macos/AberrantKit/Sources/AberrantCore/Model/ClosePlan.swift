public enum CloseScope: Equatable, Sendable {
    case tab(TabID)
    case tabs(Set<TabID>)
    case window
    case quit
}

public struct LiveFacts: Equatable, Sendable {
    public let liveProcessTabs: Set<TabID>
    public let pendingSaveTabs: Set<TabID>

    public init(liveProcessTabs: Set<TabID> = [], pendingSaveTabs: Set<TabID> = []) {
        self.liveProcessTabs = liveProcessTabs
        self.pendingSaveTabs = pendingSaveTabs
    }
}

public struct ClosePlan: Equatable, Sendable {
    public enum Reason: Hashable, Sendable {
        case liveProcess
        case unsavedEdits
        case pendingSave
    }

    public struct AffectedTab: Equatable, Sendable {
        public let id: TabID
        public let reasons: Set<Reason>
    }

    public struct ProjectGroup: Equatable, Sendable {
        public let project: ProjectID
        public let tabs: [AffectedTab]
    }

    public enum Decision: Equatable, Sendable {
        case close
        case confirm
        /// Recompute the plan with fresh state and facts after the saves finish.
        case waitForSaves
    }

    public let groups: [ProjectGroup]

    public var decision: Decision {
        if groups.contains(where: { $0.tabs.contains { $0.reasons.contains(.pendingSave) } }) {
            return .waitForSaves
        }
        return groups.isEmpty ? .close : .confirm
    }
}

public func closePlan(_ state: WorkspaceState, closing: CloseScope, facts: LiveFacts) -> ClosePlan {
    let tabIDs: Set<TabID>?
    switch closing {
    case .tab(let id): tabIDs = [id]
    case .tabs(let ids): tabIDs = ids
    case .window, .quit: tabIDs = nil
    }

    let groups: [ClosePlan.ProjectGroup] = state.projects.compactMap { project in
        let affected: [ClosePlan.AffectedTab] = state.tabs[project.id, default: []].compactMap { tab in
            if let tabIDs, !tabIDs.contains(tab.id) { return nil }
            var reasons: Set<ClosePlan.Reason> = []
            if facts.liveProcessTabs.contains(tab.id) { reasons.insert(.liveProcess) }
            if tab.hasUnsavedEdits { reasons.insert(.unsavedEdits) }
            if facts.pendingSaveTabs.contains(tab.id) { reasons.insert(.pendingSave) }
            return reasons.isEmpty ? nil : .init(id: tab.id, reasons: reasons)
        }
        return affected.isEmpty ? nil : .init(project: project.id, tabs: affected)
    }
    return ClosePlan(groups: groups)
}
