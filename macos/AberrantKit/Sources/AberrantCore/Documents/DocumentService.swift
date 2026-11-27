import Foundation

public struct DocumentVersion: Hashable, Sendable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct DocumentSnapshot: Equatable, Sendable {
    public let url: URL
    public let text: String
    public let version: DocumentVersion

    public init(url: URL, text: String, version: DocumentVersion) {
        self.url = url
        self.text = text
        self.version = version
    }
}

public enum DocumentError: Error, Equatable, Sendable {
    case notFound(URL)
    case conflict(current: DocumentSnapshot?)
}

public protocol DocumentService: Sendable {
    func load(_ url: URL) async throws -> DocumentSnapshot

    /// Throws DocumentError.conflict if the file changed or disappeared since the expected version.
    func save(_ text: String, to url: URL, expectedVersion: DocumentVersion) async throws -> DocumentSnapshot
}

public actor InMemoryDocumentService: DocumentService {
    private var documents: [URL: DocumentSnapshot]

    public init(documents: [DocumentSnapshot] = []) {
        self.documents = Dictionary(uniqueKeysWithValues: documents.map { ($0.url.standardizedFileURL, $0) })
    }

    public func load(_ url: URL) async throws -> DocumentSnapshot {
        guard let snapshot = documents[url.standardizedFileURL] else {
            throw DocumentError.notFound(url)
        }
        return snapshot
    }

    public func save(_ text: String, to url: URL, expectedVersion: DocumentVersion) async throws -> DocumentSnapshot {
        let key = url.standardizedFileURL
        let current = documents[key]
        guard let current, current.version == expectedVersion else {
            throw DocumentError.conflict(current: current)
        }
        if current.text.utf8.elementsEqual(text.utf8) { return current }
        let saved = DocumentSnapshot(url: current.url, text: text, version: DocumentVersion(UUID().uuidString))
        documents[key] = saved
        return saved
    }
}
