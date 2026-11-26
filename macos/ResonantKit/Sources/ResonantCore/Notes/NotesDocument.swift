import CryptoKit
import Foundation

public struct NotesDocument: Equatable, Sendable {
    public let snapshot: NotesSnapshot

    public init(content: String) {
        snapshot = NotesSnapshot(content: content, revision: Self.digest(content))
    }

    public func updating(content: String, baseRevision: String) throws -> Self {
        guard baseRevision == snapshot.revision else { throw NotesError.conflict }
        return Self(content: content)
    }

    public func appending(_ text: String) -> Self {
        let content = snapshot.content
        let separator = content.last?.isNewline == false ? "\n" : ""
        return Self(content: content + separator + text)
    }

    public static func fileURL(
        projectDirectory: URL,
        isGitRepository: Bool,
        applicationSupportDirectory: URL
    ) -> URL {
        let project = projectDirectory.standardizedFileURL
        if isGitRepository {
            return project.appending(path: ".resonant/scratchpad.md", directoryHint: .notDirectory)
        }
        let projectKey = digest(project.path)
        return applicationSupportDirectory.appending(
            path: "resonant/projects/\(projectKey)/scratchpad.md", directoryHint: .notDirectory
        )
    }

    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
