import Combine
import Foundation
import os

/// Runs stage and unstage calls and keeps the last failure for the Changes panel to show.
/// A later success clears it.
@MainActor
public final class StagingFeedback: ObservableObject {
    @Published public private(set) var message: String?

    private static let logger = Logger(subsystem: "aberrant", category: "changes")

    public init() {}

    public func setStaged(
        _ changes: [GitChange], staged: Bool, using git: any GitService, containing root: URL
    ) async {
        do {
            if let worktree = try await git.worktree(containing: root) {
                try await git.setStaged(changes, staged: staged, in: worktree)
            }
            message = nil
        } catch {
            Self.logger.error("git \(staged ? "stage" : "unstage") failed: \(String(describing: error))")
            message = staged ? "Couldn’t stage changes" : "Couldn’t unstage changes"
        }
    }
}
