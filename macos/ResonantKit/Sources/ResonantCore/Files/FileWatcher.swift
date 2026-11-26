import CoreServices
import Foundation

public enum FileWatcher {
    public enum Failure: Error {
        case cannotWatch(URL)
    }

    /// What changed on disk during one burst of events.
    public enum Change: Equatable, Sendable {
        /// The real absolute paths of the files and directories created, removed, renamed or written.
        case paths(Set<String>)
        /// Events were dropped or a watched root itself moved, so anything under the roots may have changed.
        case unknown

        func merging(_ other: Change) -> Change {
            guard case .paths(let paths) = self, case .paths(let others) = other else { return .unknown }
            return .paths(paths.union(others))
        }
    }

    /// Emits one change for a burst anywhere under the roots, after 300 ms of quiet. A root may be a file, or not exist
    /// yet, as long as its parent directory does. Nothing under `excluded` is reported. Cancel the consuming task to
    /// stop watching.
    public static func changes(in roots: [URL], excluding excluded: [URL] = []) throws -> AsyncStream<Change> {
        // FSEvents can miss the creation of a root that is not a directory, so such a root is watched through its
        // parent and its events picked out by path.
        var watched: [String] = []
        var reported: [String] = []
        for root in roots {
            if let directory = realPath(root), isDirectory(directory) {
                watched.append(directory)
                reported.append(directory)
            } else if let parent = realPath(root.deletingLastPathComponent()), isDirectory(parent) {
                watched.append(parent)
                reported.append(parent + "/" + root.lastPathComponent)
            } else {
                throw Failure.cannotWatch(root)
            }
        }

        let (changes, continuation) = AsyncStream<Change>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let watch = Watch(continuation: continuation, reported: reported)
        try watch.start(at: watched, excluding: excluded.map { realPath($0) ?? $0.path })
        continuation.onTermination = { _ in watch.stop() }
        return changes
    }

    /// The path FSEvents reports for `url`, with symlinks resolved (`/private/var` for `/var`); nil if it doesn't exist.
    static func realPath(_ url: URL) -> String? {
        guard url.isFileURL, let resolved = realpath(url.path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Gathers the changes submitted until 300 ms pass without one, then emits them merged. Call it from one queue.
    final class Debounce {
        private let schedule: (DispatchTimeInterval, DispatchWorkItem) -> Void
        private let emit: (Change) -> Void
        private var pending: DispatchWorkItem?
        private var gathered: Change?

        init(schedule: @escaping (DispatchTimeInterval, DispatchWorkItem) -> Void, emit: @escaping (Change) -> Void) {
            self.schedule = schedule
            self.emit = emit
        }

        func submit(_ change: Change) {
            pending?.cancel()
            gathered = gathered?.merging(change) ?? change
            let work = DispatchWorkItem { [weak self] in
                guard let self, let gathered = self.gathered else { return }
                self.gathered = nil
                self.pending = nil
                self.emit(gathered)
            }
            pending = work
            schedule(.milliseconds(300), work)
        }

        func cancel() {
            pending?.cancel()
            pending = nil
            gathered = nil
        }
    }
}

// The serial queue owns the FSEvents stream and pending emission.
private final class Watch: @unchecked Sendable {
    private static let unknownFlags = FSEventStreamEventFlags(
        kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
            | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped
            | kFSEventStreamEventFlagRootChanged
    )

    private let queue: DispatchQueue
    private let reported: [String]
    private var events: FSEventStreamRef?
    private let pending: FileWatcher.Debounce

    init(continuation: AsyncStream<FileWatcher.Change>.Continuation, reported: [String]) {
        let queue = DispatchQueue(label: "resonant.file-watcher")
        self.queue = queue
        self.reported = reported
        pending = FileWatcher.Debounce { delay, work in
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        } emit: { change in
            // The stream holds one unread change; fold a newer one into it rather than lose its paths.
            if case .dropped(let unread) = continuation.yield(change) {
                continuation.yield(unread.merging(change))
            }
        }
    }

    func start(at roots: [String], excluding excluded: [String]) throws {
        try queue.sync {
            var context = FSEventStreamContext()
            context.info = Unmanaged.passUnretained(self).toOpaque()
            let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
                | kFSEventStreamCreateFlagUseCFTypes
            guard let events = FSEventStreamCreate(
                nil, { _, info, count, paths, flags, _ in
                    guard let info else { return }
                    let paths = unsafeBitCast(paths, to: NSArray.self)
                    Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue().received(
                        (0..<count).map { (paths[$0] as? String, flags[$0]) }
                    )
                }, &context, roots as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.05, FSEventStreamCreateFlags(flags)
            ) else {
                throw FileWatcher.Failure.cannotWatch(URL(fileURLWithPath: roots[0]))
            }
            FSEventStreamSetDispatchQueue(events, queue)
            if !excluded.isEmpty { FSEventStreamSetExclusionPaths(events, excluded as CFArray) }
            guard FSEventStreamStart(events) else {
                FSEventStreamInvalidate(events)
                FSEventStreamRelease(events)
                throw FileWatcher.Failure.cannotWatch(URL(fileURLWithPath: roots[0]))
            }
            self.events = events
        }
    }

    func stop() {
        queue.async {
            self.pending.cancel()
            guard let events = self.events else { return }
            FSEventStreamStop(events)
            FSEventStreamInvalidate(events)
            FSEventStreamRelease(events)
            self.events = nil
        }
    }

    private func received(_ events: [(path: String?, flags: FSEventStreamEventFlags)]) {
        if events.contains(where: { $0.path == nil || $0.flags & Self.unknownFlags != 0 }) {
            return pending.submit(.unknown)
        }
        let paths = events.compactMap(\.path).filter { path in
            reported.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        if !paths.isEmpty { pending.submit(.paths(Set(paths))) }
    }
}
