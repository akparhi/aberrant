import ResonantCore
import SwiftUI

extension GalleryScene {
    static let diffTabScenes: [GalleryScene] = [
        GalleryScene("diff-tab", size: CGSize(width: 1180, height: 440)) { _ in
            DiffTabView(diff: projectRowDiff, staged: false, headCommit: "a1f3c09")
        },
        GalleryScene("diff-tab-split", size: CGSize(width: 1180, height: 440)) { _ in
            DiffTabView(diff: projectRowDiff, staged: false, headCommit: "a1f3c09", layout: .split)
        },
    ]

    /// The unstaged ProjectRow.swift diff from the Y6rRy mock.
    private static let projectRowDiff: GitDiff = {
        let path = RepoPath(rawValue: "Sources/Sidebar/ProjectRow.swift")
        return GitDiff(oldPath: path, newPath: path, content: .text([
            GitDiffHunk(oldLines: 7..<14, newLines: 7..<19, heading: "var body", lines: [
                GitDiffLine(.context, "  var body: some View {"),
                GitDiffLine(.context, "    HStack(spacing: 10) {"),
                GitDiffLine(.deletion, "      ProjectIcon(project)"),
                GitDiffLine(.addition, "      ProjectIcon(project, size: 16)"),
                GitDiffLine(.context, "      VStack(alignment: .leading) {"),
                GitDiffLine(.context, "        Text(project.name)"),
                GitDiffLine(.deletion, "        StatusLine(project)"),
                GitDiffLine(.addition, "        HStack(spacing: 6) {"),
                GitDiffLine(.addition, "          StatusLine(project)"),
                GitDiffLine(.addition, "          if let pr = project.pr {"),
                GitDiffLine(.addition, "            PRChip(pr)"),
                GitDiffLine(.addition, "          }"),
                GitDiffLine(.addition, "        }"),
                GitDiffLine(.context, "      }"),
            ]),
            GitDiffHunk(oldLines: 20..<24, newLines: 25..<30, heading: "indicator", lines: [
                GitDiffLine(.deletion, "  // 2 pt bar at the row edge"),
                GitDiffLine(.addition, "  // 3 pt capsule, inset 4 pt"),
                GitDiffLine(.context, "  private var indicator: some View {"),
                GitDiffLine(.deletion, "    Rectangle().frame(width: 2)"),
                GitDiffLine(.addition, "    Capsule().frame(width: 3)"),
                GitDiffLine(.addition, "      .padding(.vertical, 9)"),
                GitDiffLine(.context, "  }"),
            ]),
        ]))
    }()
}
