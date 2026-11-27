import Foundation
import AberrantCore
import SwiftUI

extension GalleryScene {
    /// The content area of mock y2L7bH: Samsung selected with no tabs.
    static let emptyProjectScenes: [GalleryScene] = [
        GalleryScene("empty-project", size: CGSize(width: 1180, height: 862)) { _ in
            EmptyProjectView(
                project: Project(
                    id: ProjectID(rawValue: "samsung"), name: "Samsung",
                    cwd: FileManager.default.homeDirectoryForCurrentUser.appending(path: "Projects/Samsung"),
                    color: .hex("#5B7FC9")
                ),
                launchers: [WorkspaceFixtures.claude, WorkspaceFixtures.codex],
                shell: "/bin/zsh"
            ) { _ in }
        }
    ]
}
