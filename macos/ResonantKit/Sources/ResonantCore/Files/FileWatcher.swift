import CoreServices
import Foundation

public enum FileWatcher {
    public enum Failure: Error {
        case cannotWatch(URL)
    }

    /// Emits one invalidation for changes anywhere under the directories, after 300 ms of quiet. Cancel the consuming
    /// task to stop watching.
    public static func changes(in directories: [URL]) throws -> AsyncStream<Void> {
        let roots = try directories.map { directory in
            let root = directory.resolvingSymlinksInPath()
            var isDirectory: ObjCBool = false
            guard root.isFileURL,
                  FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                throw Failure.cannotWatch(directory)
            }
            return root
        }

        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let watch = Watch(continuation: continuation)
        try watch.start(at: roots)
        continuation.onTermination = { _ in watch.stop() }
        return changes
    }

    struct Debounce {
        private let schedule: (DispatchTimeInterval, DispatchWorkItem) -> Void
        private var pending: DispatchWorkItem?

        init(schedule: @escaping (DispatchTimeInterval, DispatchWorkItem) -> Void) {
            self.schedule = schedule
        }

        mutating func submit(_ emit: @escaping () -> Void) {
            cancel()
            let work = DispatchWorkItem(block: emit)
            pending = work
            schedule(.milliseconds(300), work)
        }

        mutating func cancel() {
            pending?.cancel()
            pending = nil
        }
    }
}

// The serial queue owns the FSEvents stream and pending emission.
private final class Watch: @unchecked Sendable {
    private let queue: DispatchQueue
    private let continuation: AsyncStream<Void>.Continuation
    private var events: FSEventStreamRef?
    private var pending: FileWatcher.Debounce

    init(continuation: AsyncStream<Void>.Continuation) {
        let queue = DispatchQueue(label: "resonant.file-watcher")
        self.queue = queue
        self.continuation = continuation
        pending = FileWatcher.Debounce { delay, work in
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    func start(at roots: [URL]) throws {
        try queue.sync {
            var context = FSEventStreamContext()
            context.info = Unmanaged.passUnretained(self).toOpaque()
            let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
            guard let events = FSEventStreamCreate(
                nil, { _, info, _, _, _, _ in
                    guard let info else { return }
                    Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue().debounce()
                }, &context, roots.map(\.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.05, FSEventStreamCreateFlags(flags)
            ) else {
                throw FileWatcher.Failure.cannotWatch(roots[0])
            }
            FSEventStreamSetDispatchQueue(events, queue)
            guard FSEventStreamStart(events) else {
                FSEventStreamInvalidate(events)
                FSEventStreamRelease(events)
                throw FileWatcher.Failure.cannotWatch(roots[0])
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

    private func debounce() {
        pending.submit { [continuation] in continuation.yield(()) }
    }
}
