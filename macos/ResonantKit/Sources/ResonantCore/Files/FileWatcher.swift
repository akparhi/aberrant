import CoreServices
import Foundation

public enum FileWatcher {
    public enum Failure: Error {
        case cannotWatch(URL)
    }

    /// Emits a directory-tree invalidation after 300 ms of quiet. Cancel the consuming task to stop watching.
    public static func changes(in directory: URL) throws -> AsyncStream<Void> {
        let root = directory.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard root.isFileURL,
              FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw Failure.cannotWatch(directory)
        }

        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let watch = Watch(continuation: continuation)
        try watch.start(at: root)
        continuation.onTermination = { _ in watch.stop() }
        return changes
    }
}

// The serial queue owns the FSEvents stream and pending emission.
private final class Watch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "resonant.file-watcher")
    private let continuation: AsyncStream<Void>.Continuation
    private var events: FSEventStreamRef?
    private var pending: DispatchWorkItem?

    init(continuation: AsyncStream<Void>.Continuation) {
        self.continuation = continuation
    }

    func start(at root: URL) throws {
        try queue.sync {
            var context = FSEventStreamContext()
            context.info = Unmanaged.passUnretained(self).toOpaque()
            let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
            guard let events = FSEventStreamCreate(
                nil, { _, info, _, _, _, _ in
                    guard let info else { return }
                    Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue().debounce()
                }, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.05, FSEventStreamCreateFlags(flags)
            ) else {
                throw FileWatcher.Failure.cannotWatch(root)
            }
            FSEventStreamSetDispatchQueue(events, queue)
            guard FSEventStreamStart(events) else {
                FSEventStreamInvalidate(events)
                FSEventStreamRelease(events)
                throw FileWatcher.Failure.cannotWatch(root)
            }
            self.events = events
        }
    }

    func stop() {
        queue.async {
            self.pending?.cancel()
            self.pending = nil
            guard let events = self.events else { return }
            FSEventStreamStop(events)
            FSEventStreamInvalidate(events)
            FSEventStreamRelease(events)
            self.events = nil
        }
    }

    private func debounce() {
        pending?.cancel()
        let emission = DispatchWorkItem { [continuation] in continuation.yield(()) }
        pending = emission
        queue.asyncAfter(deadline: .now() + .milliseconds(300), execute: emission)
    }
}
