import CryptoKit
import Foundation

public actor DocumentStore: DocumentService {
    public init() {}

    public func load(_ url: URL) throws -> DocumentSnapshot {
        guard let disk = try Self.readDisk(url) else { throw DocumentError.notFound(url) }
        return try disk.snapshot(at: url)
    }

    public func save(_ text: String, to url: URL, expectedVersion: DocumentVersion) throws -> DocumentSnapshot {
        let currentDisk = try Self.readDisk(url)
        guard let disk = currentDisk, disk.version == expectedVersion else {
            let current = currentDisk.flatMap { try? $0.snapshot(at: url) }
            throw DocumentError.conflict(current: current)
        }

        let data = Data(text.utf8)
        if data == disk.data { return DocumentSnapshot(url: url, text: text, version: disk.version) }

        // Keep the symlink itself in place when replacing its target.
        try data.write(to: disk.target, options: .atomic)
        let version = try Self.version(of: data, at: disk.target)
        return DocumentSnapshot(url: url, text: text, version: version)
    }

    private struct DiskContents {
        let target: URL
        let data: Data
        let version: DocumentVersion

        func snapshot(at url: URL) throws -> DocumentSnapshot {
            guard let text = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [NSURLErrorKey: url])
            }
            return DocumentSnapshot(url: url, text: text, version: version)
        }
    }

    private static func readDisk(_ url: URL) throws -> DiskContents? {
        guard url.isFileURL else {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSURLErrorKey: url])
        }
        let target = url.resolvingSymlinksInPath()
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
            }
            let data = try Data(contentsOf: target)
            return DiskContents(target: target, data: data, version: version(of: data, attributes: attributes))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private static func version(of data: Data, at url: URL) throws -> DocumentVersion {
        version(of: data, attributes: try FileManager.default.attributesOfItem(atPath: url.path))
    }

    private static func version(of data: Data, attributes: [FileAttributeKey: Any]) -> DocumentVersion {
        let device = (attributes[.systemNumber] as? NSNumber)?.uint64Value ?? 0
        let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        return DocumentVersion("\(device):\(inode):\(modified):\(SHA256.hash(data: data))")
    }
}

extension DocumentStore {
    public struct Buffer: Sendable {
        public enum Conflict: Equatable, Sendable {
            case modified(DocumentSnapshot)
            case deleted
        }

        public private(set) var base: DocumentSnapshot
        public var text: String
        public private(set) var conflict: Conflict?

        public var isDirty: Bool { !text.utf8.elementsEqual(base.text.utf8) }

        public init(_ snapshot: DocumentSnapshot) {
            base = snapshot
            text = snapshot.text
        }

        /// Apply a disk snapshot after a watcher notification. Pass nil only if the file disappeared.
        public mutating func receiveDiskChange(_ current: DocumentSnapshot?) {
            guard let current else {
                conflict = .deleted
                return
            }
            if current.version == base.version {
                conflict = nil
            } else if isDirty {
                conflict = .modified(current)
            } else {
                self = Buffer(current)
            }
        }
    }
}
