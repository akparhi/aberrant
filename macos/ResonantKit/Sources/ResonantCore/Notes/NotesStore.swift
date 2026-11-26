import Foundation
import os

public actor NotesStore: NotesService {
    public enum StoreError: Error {
        case unknownProject(ProjectID)
        case scratchpadNotIgnored(URL)
    }

    public struct State: Equatable, Sendable {
        public enum SaveState: Equatable, Sendable {
            case saved
            case unsaved
            case conflict(disk: NotesSnapshot?)
        }

        public let document: NotesSnapshot
        public let saveState: SaveState
    }

    public enum ConflictChoice: Sendable {
        case keepDraft
        case useDisk
    }

    private let applicationSupportDirectory: URL
    private let log = Logger(subsystem: "resonant", category: "NotesStore")
    private var entries: [ProjectID: Entry] = [:]

    public init(applicationSupportDirectory: URL) {
        self.applicationSupportDirectory = applicationSupportDirectory
    }

    public func register(projectID: ProjectID, directory: URL, isGitRepository: Bool) throws {
        let url = NotesDocument.fileURL(
            projectDirectory: directory,
            isGitRepository: isGitRepository,
            applicationSupportDirectory: applicationSupportDirectory
        )
        if let entry = entries[projectID] {
            if entry.url == url { return }
            guard entry.local.document == nil else { throw NotesError.conflict }
        }
        entries[projectID] = try Entry(url: url, gitDirectory: isGitRepository ? directory : nil)
    }

    public func read(projectID: ProjectID) throws -> NotesSnapshot {
        let entry = try entry(for: projectID)
        try refresh(entry)
        return entry.current.snapshot
    }

    public func update(projectID: ProjectID, content: String, baseRevision: String) throws -> NotesSnapshot {
        let entry = try entry(for: projectID)
        try refresh(entry)
        guard !entry.local.isConflict else { throw NotesError.conflict }
        let next = try entry.current.updating(content: content, baseRevision: baseRevision)
        try persist(next, in: entry)
        return next.snapshot
    }

    public func append(projectID: ProjectID, text: String, operationKey: String) throws -> NotesSnapshot {
        let entry = try entry(for: projectID)
        if let receipt = entry.appendReceipts[operationKey] { return receipt }
        try refresh(entry)
        guard !entry.local.isConflict else { throw NotesError.conflict }
        let next = entry.current.appending(text)
        try persist(next, in: entry)
        entry.appendReceipts[operationKey] = next.snapshot
        return next.snapshot
    }

    public func states(projectID: ProjectID) throws -> AsyncStream<State> {
        let entry = try entry(for: projectID)
        let (stream, continuation) = AsyncStream<State>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let observer = UUID()
        if entry.observers.isEmpty { watch(entry, projectID: projectID) }
        do {
            try refresh(entry)
        } catch {
            if entry.observers.isEmpty { entry.stopWatching() }
            throw error
        }
        entry.observers[observer] = continuation
        continuation.yield(entry.state)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(observer, projectID: projectID) }
        }
        return stream
    }

    public func editDraft(projectID: ProjectID, content: String) throws {
        let entry = try entry(for: projectID)
        let draft = NotesDocument(content: content)
        if entry.local.isConflict {
            entry.local = .conflict(draft)
        } else if draft == entry.disk ?? Self.empty {
            entry.local = .saved
            entry.autosave?.cancel()
        } else {
            entry.local = .draft(draft)
            scheduleAutosave(entry, projectID: projectID)
        }
        entry.publish()
    }

    public func saveDraft(projectID: ProjectID) throws {
        let entry = try entry(for: projectID)
        guard !entry.local.isConflict else { throw NotesError.conflict }
        guard let draft = entry.local.document else { return }
        try persist(draft, in: entry)
    }

    public func resolveConflict(
        projectID: ProjectID, keeping choice: ConflictChoice, displayedDisk: NotesSnapshot?
    ) throws {
        let entry = try entry(for: projectID)
        try refresh(entry)
        guard case .conflict(let draft) = entry.local else { return }
        guard displayedDisk == entry.disk?.snapshot else { throw NotesError.conflict }
        switch choice {
        case .useDisk:
            entry.local = .saved
            entry.publish()
        case .keepDraft:
            try persist(draft, in: entry)
        }
    }

    private static let empty = NotesDocument(content: "")

    private func entry(for projectID: ProjectID) throws -> Entry {
        guard let entry = entries[projectID] else { throw StoreError.unknownProject(projectID) }
        return entry
    }

    @discardableResult
    private func refresh(_ entry: Entry) throws -> Bool {
        let disk = try Self.readDisk(entry.url)
        guard disk != entry.disk else { return false }
        entry.disk = disk
        if let draft = entry.local.document {
            entry.autosave?.cancel()
            entry.local = .conflict(draft)
        }
        entry.publish()
        return true
    }

    private func persist(_ document: NotesDocument, in entry: Entry) throws {
        if document != entry.disk {
            let parent = entry.url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            if let directory = entry.gitDirectory { try Self.ensureIgnored(parent: parent, project: directory) }
        }
        // Compare after setup and immediately before replace; another process can still write in between.
        guard try !refresh(entry) else { throw NotesError.conflict }
        if document != entry.disk {
            try Data(document.snapshot.content.utf8).write(to: entry.url, options: .atomic)
            entry.disk = document
        }
        entry.local = .saved
        entry.autosave?.cancel()
        entry.publish()
    }

    private static func readDisk(_ url: URL) throws -> NotesDocument? {
        do {
            let data = try Data(contentsOf: url)
            guard let content = String(bytes: data, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [NSURLErrorKey: url])
            }
            return NotesDocument(content: content)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private static func ensureIgnored(parent: URL, project: URL) throws {
        let ignore = parent.appending(path: ".gitignore", directoryHint: .notDirectory)
        do {
            try Data("*\n".utf8).write(to: ignore, options: .withoutOverwriting)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            // Existing ignore files may be tracked or user-managed.
        }
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        check.arguments = ["-C", project.path, "check-ignore", "--quiet", "--", ".resonant/scratchpad.md"]
        check.standardOutput = FileHandle.nullDevice
        check.standardError = FileHandle.nullDevice
        try check.run()
        check.waitUntilExit()
        guard check.terminationReason == .exit, check.terminationStatus == 0 else {
            throw StoreError.scratchpadNotIgnored(parent)
        }
    }

    private func scheduleAutosave(_ entry: Entry, projectID: ProjectID) {
        entry.autosave?.cancel()
        entry.autosave = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            await self?.autosaveDraft(projectID: projectID)
        }
    }

    private func autosaveDraft(projectID: ProjectID) {
        guard !Task.isCancelled else { return }
        do {
            try saveDraft(projectID: projectID)
        } catch NotesError.conflict {
        } catch {
            log.error("Notes autosave failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    private func watch(_ entry: Entry, projectID: ProjectID) {
        var root = entry.gitDirectory ?? applicationSupportDirectory
        while root.path != "/", !FileManager.default.fileExists(atPath: root.path) {
            root = root.deletingLastPathComponent()
        }
        do {
            let changes = try FileWatcher.changes(in: [root])
            entry.watcher = Task { [weak self] in
                for await _ in changes { await self?.diskChanged(projectID: projectID) }
            }
        } catch {
            log.error("Notes watcher could not start: \(error.localizedDescription, privacy: .private)")
        }
    }

    private func diskChanged(projectID: ProjectID) {
        guard !Task.isCancelled, let entry = entries[projectID], !entry.observers.isEmpty else { return }
        do {
            try refresh(entry)
        } catch {
            log.error("Notes reload failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    private func removeObserver(_ observer: UUID, projectID: ProjectID) {
        guard let entry = entries[projectID] else { return }
        entry.observers.removeValue(forKey: observer)
        if entry.observers.isEmpty { entry.stopWatching() }
    }

    private final class Entry {
        enum Local {
            case saved
            case draft(NotesDocument)
            case conflict(NotesDocument)

            var document: NotesDocument? {
                switch self {
                case .saved: nil
                case .draft(let document), .conflict(let document): document
                }
            }

            var isConflict: Bool {
                if case .conflict = self { return true }
                return false
            }
        }

        let url: URL
        let gitDirectory: URL?
        var disk: NotesDocument?
        var local = Local.saved
        var appendReceipts: [String: NotesSnapshot] = [:]
        var autosave: Task<Void, Never>?
        var watcher: Task<Void, Never>?
        var observers: [UUID: AsyncStream<State>.Continuation] = [:]

        init(url: URL, gitDirectory: URL?) throws {
            self.url = url
            self.gitDirectory = gitDirectory
            disk = try NotesStore.readDisk(url)
        }

        deinit {
            autosave?.cancel()
            stopWatching()
            for observer in observers.values { observer.finish() }
        }

        var current: NotesDocument { local.document ?? disk ?? NotesStore.empty }

        var state: State {
            let saveState: State.SaveState = switch local {
            case .saved: .saved
            case .draft: .unsaved
            case .conflict: .conflict(disk: disk?.snapshot)
            }
            return State(document: current.snapshot, saveState: saveState)
        }

        func publish() {
            let value = state
            for observer in observers.values { observer.yield(value) }
        }

        func stopWatching() {
            watcher?.cancel()
            watcher = nil
        }
    }
}
