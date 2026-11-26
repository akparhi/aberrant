import CryptoKit
import Foundation

public struct NotesSnapshot: Equatable, Sendable {
    public let content: String
    public let revision: String

    public init(content: String, revision: String) {
        self.content = content
        self.revision = revision
    }
}

public enum NotesError: Error {
    case conflict
}

public protocol NotesService: Sendable {
    func read(projectID: ProjectID) async throws -> NotesSnapshot

    func update(projectID: ProjectID, content: String, baseRevision: String) async throws -> NotesSnapshot

    /// Replaying an append with the same operation key must not append the text again.
    func append(projectID: ProjectID, text: String, operationKey: String) async throws -> NotesSnapshot
}

public actor FakeNotesService: NotesService {
    private var contentByProject: [ProjectID: String]
    private var appendsByProject: [ProjectID: [String: NotesSnapshot]] = [:]

    public init(contents: [ProjectID: String] = [:]) {
        contentByProject = contents
    }

    public func read(projectID: ProjectID) async -> NotesSnapshot {
        snapshot(contentByProject[projectID, default: ""])
    }

    public func update(projectID: ProjectID, content: String, baseRevision: String) async throws -> NotesSnapshot {
        let current = snapshot(contentByProject[projectID, default: ""])
        guard current.revision == baseRevision else { throw NotesError.conflict }
        contentByProject[projectID] = content
        return snapshot(content)
    }

    public func append(projectID: ProjectID, text: String, operationKey: String) async -> NotesSnapshot {
        if let applied = appendsByProject[projectID]?[operationKey] {
            return applied
        }
        let current = contentByProject[projectID, default: ""]
        let separator = current.isEmpty || current.hasSuffix("\n") ? "" : "\n"
        let content = current + separator + text
        let applied = snapshot(content)
        contentByProject[projectID] = content
        appendsByProject[projectID, default: [:]][operationKey] = applied
        return applied
    }

    private func snapshot(_ content: String) -> NotesSnapshot {
        let revision = SHA256.hash(data: Data(content.utf8)).map { String(format: "%02x", $0) }.joined()
        return NotesSnapshot(content: content, revision: revision)
    }
}
