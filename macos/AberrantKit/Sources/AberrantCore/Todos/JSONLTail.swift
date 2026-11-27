import Darwin
import Foundation

/// Reads a growing JSONL file on demand without keeping it open between polls.
public struct JSONLTail: Sendable {
    public struct Batch: Equatable, Sendable {
        /// Complete records with their original newline delimiters.
        public let records: Data
        /// Discard any state derived from earlier batches before applying these records.
        public let didReset: Bool
    }

    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
    }

    private struct Cursor {
        let identity: Identity
        let offset: UInt64
        let checkpoint: Data
        let partial: Data
        let skippingFragment: Bool
    }

    private static let initialLimit: UInt64 = 4 * 1024 * 1024
    private static let checkpointSize = 64
    private static let newline: UInt8 = 0x0A

    private let url: URL
    private var cursor: Cursor?

    public init(url: URL) {
        self.url = url
    }

    public mutating func read() throws -> Batch {
        let descriptor = try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            return Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        }
        guard descriptor >= 0 else {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            guard code == .ENOENT else { throw POSIXError(code) }
            let didReset = cursor != nil
            cursor = nil
            return Batch(records: Data(), didReset: didReset)
        }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }

        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard metadata.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EINVAL) }
        let identity = Identity(device: metadata.st_dev, inode: metadata.st_ino)
        let size = UInt64(metadata.st_size)
        let previous = try matchingCursor(in: file, identity: identity, size: size)
        let didReset = previous == nil && cursor != nil
        let offset = previous?.offset ?? (size - min(size, Self.initialLimit))
        try file.seek(toOffset: offset)
        let bytes = try file.read(upToCount: Int(size - offset)) ?? Data()

        var checkpoint = previous?.checkpoint ?? Data()
        checkpoint.append(bytes.suffix(Self.checkpointSize))
        var pending = previous?.partial ?? Data()
        var skippingFragment = previous?.skippingFragment ?? (offset > 0)
        if !skippingFragment {
            pending.append(bytes)
        } else if let newline = bytes.firstIndex(of: Self.newline) {
            pending.append(bytes[bytes.index(after: newline)...])
            skippingFragment = false
        }

        let end = pending.lastIndex(of: Self.newline).map { pending.index(after: $0) } ?? pending.startIndex
        cursor = Cursor(
            identity: identity,
            offset: offset + UInt64(bytes.count),
            checkpoint: Data(checkpoint.suffix(Self.checkpointSize)),
            partial: pending.subdata(in: end..<pending.endIndex),
            skippingFragment: skippingFragment
        )
        return Batch(records: Data(pending[..<end]), didReset: didReset)
    }

    private func matchingCursor(in file: FileHandle, identity: Identity, size: UInt64) throws -> Cursor? {
        guard let cursor, cursor.identity == identity, cursor.offset <= size else { return nil }
        guard !cursor.checkpoint.isEmpty else { return cursor }
        // Copy-truncate can regrow past the old offset before the next poll.
        try file.seek(toOffset: cursor.offset - UInt64(cursor.checkpoint.count))
        let checkpoint = try file.read(upToCount: cursor.checkpoint.count)
        return checkpoint == cursor.checkpoint ? cursor : nil
    }
}
