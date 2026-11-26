import Combine
import Foundation
import ResonantCore

/// Turns each terminal tab's OSC 9;4 progress and bell into passive status signals. The reducer applies
/// them only while the tab has no agent instance.
@MainActor
final class PassiveSignals {
    private struct Watch {
        let tab: TabID
        let progress: AnyCancellable
    }

    private let host: SessionHost
    private let send: (WorkspaceCommand) -> Void
    private var watches: [ObjectIdentifier: Watch] = [:]
    /// The surfaces of each tab that show progress. A tab is working while any of its splits is.
    private var progressing: [TabID: Set<ObjectIdentifier>] = [:]
    private var tree: AnyCancellable?
    private var bell: NSObjectProtocol?

    init(controller: ResonantWindowController, send: @escaping (WorkspaceCommand) -> Void) {
        host = controller.host
        self.send = send
        // `@Published` emits before the tree is stored, so read the host once the assignment lands.
        tree = controller.$surfaceTree.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
        bell = NotificationCenter.default.addObserver(forName: .ghosttyBellDidRing, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let surface = note.object as? Ghostty.SurfaceView,
                      let tab = self.host.tab(containing: surface) else { return }
                self.send(.signal(tab, nil, .bell))
            }
        }
        sync()
    }

    deinit {
        if let bell { NotificationCenter.default.removeObserver(bell) }
    }

    /// Watches every surface the host holds and drops the ones it no longer holds. Splits and closes in the
    /// shown tab sync on their own; call this after the host creates or discards a tab.
    func sync() {
        var current: [ObjectIdentifier: (TabID, Ghostty.SurfaceView)] = [:]
        for tab in host.materializedTabs {
            for surface in host.surfaces(of: tab) { current[ObjectIdentifier(surface)] = (tab, surface) }
        }
        for (id, watch) in watches where current[id] == nil {
            watches[id] = nil
            setProgress(false, of: id, in: watch.tab)
        }
        for (id, (tab, surface)) in current where watches[id] == nil {
            let progress = surface.$progressReport.map { $0 != nil }.removeDuplicates().sink { [weak self] active in
                MainActor.assumeIsolated { self?.setProgress(active, of: id, in: tab) }
            }
            watches[id] = Watch(tab: tab, progress: progress)
        }
    }

    private func setProgress(_ active: Bool, of surface: ObjectIdentifier, in tab: TabID) {
        var surfaces = progressing[tab] ?? []
        let wasActive = !surfaces.isEmpty
        if active { surfaces.insert(surface) } else { surfaces.remove(surface) }
        progressing[tab] = surfaces.isEmpty ? nil : surfaces
        if wasActive != !surfaces.isEmpty { send(.signal(tab, nil, .progress(!surfaces.isEmpty))) }
    }
}
