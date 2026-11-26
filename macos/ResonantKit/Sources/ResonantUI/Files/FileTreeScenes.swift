import ResonantCore
import SwiftUI

extension GalleryScene {
    /// `files` reproduces the upper area of mock frame s0vi9 (320 × 490 pt) so it diffs against the mock crop.
    static let filesScenes: [GalleryScene] = [
        GalleryScene("files", size: CGSize(width: 320, height: 490)) { _ in
            FilesGallery(query: "")
        },
        GalleryScene("files-search", size: CGSize(width: 320, height: 160)) { _ in
            FilesGallery(query: "panel")
        },
    ]
}

private struct FilesGallery: View {
    let query: String

    var body: some View {
        let fake = FixtureFileTree()
        let source = FileTreeView.Source(children: { fake.children(of: $0) }, search: { fake.search($0) })
        let expanded = ["design", "macos", "macos/Sources", "macos/Sources/Sidebar"].map(RepoPath.init(rawValue:))
        let modes = AreaModeBar<UpperMode>(options: [(.files, "Files", nil), (.changes, "Changes", "6")],
                                           selection: .files)
        FileTreeView(
            source: source, modeControls: AnyView(modes),
            selected: RepoPath(rawValue: "macos/Sources/Sidebar/ProjectRow.swift"),
            initial: .init(rows: query.isEmpty ? fake.children(of: nil) : fake.search(query), query: query,
                           expandedChildren: Dictionary(uniqueKeysWithValues: expanded.map { ($0, fake.children(of: $0)) }))
        ) { _, _ in }
    }
}

private struct FixtureFileTree: Sendable {
    private let entries: [FileTreeView.Entry] = [
        entry(".github", kind: .directory),
        entry("design", kind: .directory),
        entry("macos", kind: .directory),
        entry("src", kind: .directory),
        entry("build.zig"),
        entry("notes.md", unstaged: .untracked),
        entry("README.md"),
        entry("design/resonant.pen", unstaged: .modified),
        entry("macos/Sources", kind: .directory),
        entry("macos/Sources/Sidebar", kind: .directory),
        entry("macos/Sources/TabStrip.swift"),
        entry("macos/Sources/Sidebar/ProjectRow.swift", staged: .modified, unstaged: .modified),
        entry("macos/Sources/Sidebar/PRChip.swift", staged: .added),
        entry("macos/Sources/Sidebar/RightPanel.swift", staged: .added),
        entry("macos/Sources/Sidebar/RailView.swift", unstaged: .deleted),
    ]

    func children(of directory: RepoPath?) -> [FileTreeView.Entry] {
        entries.filter { entry in
            guard let slash = entry.path.rawValue.lastIndex(of: "/") else { return directory == nil }
            return entry.path.rawValue[..<slash] == directory?.rawValue[...]
        }
    }

    func search(_ query: String) -> [FileTreeView.Entry] {
        entries.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private static func entry(
        _ path: String, kind: FileTreeModel.Entry.Kind = .file,
        staged: GitChange.Kind? = nil, unstaged: GitChange.Kind? = nil
    ) -> FileTreeView.Entry {
        FileTreeView.Entry(path: RepoPath(rawValue: path), name: String(path.split(separator: "/").last ?? ""),
                           kind: kind, staged: staged, unstaged: unstaged)
    }
}
