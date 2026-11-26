import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prTabScenes: [GalleryScene] = [
        GalleryScene("pr-tab", size: CGSize(width: 1180, height: 862)) { _ in
            let files = PRCodeMockFixture.files
            let selected = files[0]
            PRTabView {
                PRFileDiffHeader(
                    file: selected, fileNumber: 1, fileCount: files.count,
                    viewedCount: files.filter(\.isViewed).count
                )
            } files: {
                PRCodeView(
                    files: files, hasMore: false, selected: selected.path,
                    onSelect: { _ in }, onSetViewed: { _, _ in }, onLoadMore: {}
                )
            } diff: {
                PRFileDiffView(file: selected, patch: .text(PRCodeMockFixture.projectRowPatch))
            }
        },
    ]
}

/// The PR in pen.dev frame xsBUs ("PR popped out as a tab, Code view").
enum PRCodeMockFixture {
    static let files: [PullRequestFile] = [
        file("Sources/Sidebar/ProjectRow.swift", 10, 4, viewed: true),
        file("Sources/Sidebar/ProjectIcon.swift", 42, 0, viewed: true),
        file("Sources/Sidebar/SidebarView.swift", 18, 12, viewed: true),
        file("Sources/PullRequests/PRChip.swift", 30, 8),
        file("Sources/PullRequests/CheckGlyph.swift", 12, 0),
        file("Sources/Theme/Theme+Colors.swift", 6, 6),
        file("Sources/PullRequests/PRViewerView.swift", 0, 4),
        file("Package.resolved", 2, 0),
    ]

    static let projectRowPatch = """
        @@ -7,7 +7,10 @@ var body
           var body: some View {
             HStack(spacing: 8) {
        -      ProjectIcon(project)
        +      ProjectIcon(project, size: 16)
               VStack(alignment: .leading) {
                 Text(project.name)
        -        StatusLine(project.status)
        +        StatusLine(project.status)
        +        if let pr = project.pullRequest {
        +          PRChip(pr)
        +        }
               }
        @@ -31,2 +31,2 @@ struct ProjectRow
        -    .padding(.vertical, 6)
        +    .padding(.vertical, 8)
           }
        """

    private static func file(_ path: String, _ additions: Int, _ deletions: Int, viewed: Bool = false) -> PullRequestFile {
        PullRequestFile(
            path: RepoPath(rawValue: path), status: .modified, additions: additions, deletions: deletions, isViewed: viewed
        )
    }
}
