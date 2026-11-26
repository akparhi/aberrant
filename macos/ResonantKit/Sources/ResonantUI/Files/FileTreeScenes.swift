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
            source: source, status: fake.status, modeControls: AnyView(modes),
            selected: RepoPath(rawValue: "macos/Sources/Sidebar/ProjectRow.swift"),
            initial: .init(rows: query.isEmpty ? fake.children(of: nil) : fake.search(query), query: query,
                           expandedChildren: Dictionary(uniqueKeysWithValues: expanded.map { ($0, fake.children(of: $0)) }))
        ) { _, _ in }
    }
}

private struct FixtureFileTree: Sendable {
    private let entries: [FileTreeView.Entry] = [
        ".github/", "design/", "macos/", "src/", "build.zig", "notes.md", "README.md", "design/resonant.pen",
        "macos/Sources/", "macos/Sources/Sidebar/", "macos/Sources/TabStrip.swift",
        "macos/Sources/Sidebar/ProjectRow.swift", "macos/Sources/Sidebar/PRChip.swift",
        "macos/Sources/Sidebar/RightPanel.swift", "macos/Sources/Sidebar/RailView.swift",
    ].map(Self.entry)

    let status = GitStatus(
        staged: [
            change("macos/Sources/Sidebar/ProjectRow.swift", .modified),
            change("macos/Sources/Sidebar/PRChip.swift", .added),
            change("macos/Sources/Sidebar/RightPanel.swift", .added),
        ],
        unstaged: [
            change("notes.md", .untracked),
            change("design/resonant.pen", .modified),
            change("macos/Sources/Sidebar/ProjectRow.swift", .modified),
            change("macos/Sources/Sidebar/RailView.swift", .deleted),
        ]
    )

    func children(of directory: RepoPath?) -> [FileTreeView.Entry] {
        entries.filter { entry in
            guard let slash = entry.path.rawValue.lastIndex(of: "/") else { return directory == nil }
            return entry.path.rawValue[..<slash] == directory?.rawValue[...]
        }
    }

    func search(_ query: String) -> [FileTreeView.Entry] {
        entries.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// A trailing slash marks a directory.
    private static func entry(_ path: String) -> FileTreeView.Entry {
        let isDirectory = path.hasSuffix("/")
        let path = isDirectory ? String(path.dropLast()) : path
        return FileTreeView.Entry(path: RepoPath(rawValue: path), name: String(path.split(separator: "/").last ?? ""),
                                  kind: isDirectory ? .directory : .file)
    }

    private static func change(_ path: String, _ kind: GitChange.Kind) -> GitChange {
        GitChange(path: RepoPath(rawValue: path), kind: kind)
    }
}
