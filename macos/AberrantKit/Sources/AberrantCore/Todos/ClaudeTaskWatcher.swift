import CoreServices
import Foundation

public struct ClaudeTaskWatcher: Sendable {
    public enum Snapshot: Equatable, Sendable {
        case missing
        case present([URL])
    }

    public enum WatchError: Error {
        case couldNotStart
    }

    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// Yields an initial scan and rescans after task file events. An unchanged file list can contain edited files.
    public func updates() -> AsyncThrowingStream<Snapshot, Error> {
        let (updates, continuation) = AsyncThrowingStream<Snapshot, Error>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        guard directory.isFileURL else {
            continuation.finish(throwing: WatchError.couldNotStart)
            return updates
        }
        let parent = existingParent()
        guard let canonicalPath = realpath(parent.path, nil) else {
            continuation.finish(throwing: WatchError.couldNotStart)
            return updates
        }
        defer { free(canonicalPath) }
        let root = URL(fileURLWithPath: String(cString: canonicalPath), isDirectory: true)
        let suffix = directory.standardizedFileURL.pathComponents.dropFirst(parent.pathComponents.count)
        let watched = root.appending(path: suffix.joined(separator: "/"))
        let queue = DispatchQueue(label: "aberrant.claude-task-watcher")
        let scan = Scan(directory: watched, continuation: continuation)
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(scan).toOpaque()
        context.retain = { info in info.map { UnsafeRawPointer(Unmanaged<Scan>.fromOpaque($0).retain().toOpaque()) } }
        context.release = { info in
            if let info { Unmanaged<Scan>.fromOpaque(info).release() }
        }
        guard let stream = FSEventStreamCreate(
            nil,
            { _, info, count, paths, flags, _ in
                guard let info else { return }
                let scan = Unmanaged<Scan>.fromOpaque(info).takeUnretainedValue()
                let paths = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                for index in 0..<count {
                    if flags[index] & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 ||
                        scan.affectsTasks(String(cString: paths[index])) {
                        scan.publish()
                        break
                    }
                }
            },
            &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        ) else {
            continuation.finish(throwing: WatchError.couldNotStart)
            return updates
        }
        queue.sync {
            FSEventStreamSetDispatchQueue(stream, queue)
            guard FSEventStreamStart(stream) else {
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                continuation.finish(throwing: WatchError.couldNotStart)
                return
            }
            let subscription = Subscription(stream: stream, queue: queue)
            continuation.onTermination = { _ in subscription.stop() }
            scan.publish()
        }
        return updates
    }

    private func existingParent() -> URL {
        var parent = directory.standardizedFileURL.deletingLastPathComponent()
        while parent.path != "/" {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue {
                break
            }
            parent.deleteLastPathComponent()
        }
        return parent
    }

    private final class Scan: Sendable {
        let directory: URL
        let continuation: AsyncThrowingStream<Snapshot, Error>.Continuation

        init(directory: URL, continuation: AsyncThrowingStream<Snapshot, Error>.Continuation) {
            self.directory = directory
            self.continuation = continuation
        }

        func affectsTasks(_ path: String) -> Bool {
            let directoryPath = directory.path
            if path == directoryPath || directoryPath.hasPrefix(path + "/") { return true }
            guard path.hasPrefix(directoryPath + "/") else { return false }
            let name = path.dropFirst(directoryPath.count + 1)
            return !name.contains("/") && !name.hasPrefix(".") && name.hasSuffix(".json")
        }

        func publish() {
            do {
                let files = try FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
                )
                continuation.yield(.present(files.filter { $0.pathExtension == "json" && !$0.hasDirectoryPath }.sorted {
                    $0.lastPathComponent < $1.lastPathComponent
                }))
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                continuation.yield(.missing)
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }

    private final class Subscription: @unchecked Sendable {
        let stream: FSEventStreamRef
        let queue: DispatchQueue

        init(stream: FSEventStreamRef, queue: DispatchQueue) {
            self.stream = stream
            self.queue = queue
        }

        func stop() {
            queue.async { [self] in
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
        }
    }
}
