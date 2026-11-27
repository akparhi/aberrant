import AberrantCore
import SwiftUI

extension GalleryScene {
    static let diffUnifiedScenes = [
        GalleryScene("diff-unified", size: CGSize(width: 760, height: 440)) { _ in
            DiffTextView(diff: unifiedFixture)
        },
    ]

    private static let unifiedFixture: GitDiff = {
        let path = RepoPath(rawValue: "Sources/Sidebar/ProjectRow.swift")
        let hunks = (0..<500).map { index in
            let oldStart = 7 + index * 24
            let newStart = oldStart + index
            return GitDiffHunk(
                oldLines: oldStart..<(oldStart + 8),
                newLines: newStart..<(newStart + 9),
                heading: "private var projectRow\(index + 1): some View",
                lines: [
                    GitDiffLine(.context, "    HStack(spacing: 10) {"),
                    GitDiffLine(.context, "        ProjectIcon(project)"),
                    GitDiffLine(.deletion, "        Text(project.name)"),
                    GitDiffLine(.addition, "        Text(project.name)"),
                    GitDiffLine(.addition, "            .fontWeight(.medium)"),
                    GitDiffLine(.context, "        Spacer()"),
                    GitDiffLine(.context, "        StatusChip(project.status)"),
                    GitDiffLine(.context, "    }"),
                    GitDiffLine(.context, "    .padding(.vertical, 6)"),
                    GitDiffLine(.context, "}"),
                ]
            )
        }
        return GitDiff(oldPath: path, newPath: path, content: .text(hunks))
    }()
}
