import ResonantCore
import SwiftUI

extension GalleryScene {
    static let filesScenes: [GalleryScene] = [
        GalleryScene("files", size: CGSize(width: 624, height: 238)) { _ in
            FilesGallery()
        },
    ]
}

private struct FilesGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        let fake = FixtureFileTree()
        let source = FileTreeView.Source(children: { fake.children(of: $0) }, search: { fake.search($0) })
        let folder = RepoPath(rawValue: "Sources")
        let query = "panel"
        HStack(spacing: 1) {
            FileTreeView(source: source, initial: .init(rows: fake.children(of: nil),
                                                       expandedChildren: [folder: fake.children(of: folder)])) { _, _ in }
            FileTreeView(source: source, initial: .init(rows: fake.search(query), query: query)) { _, _ in }
        }
        .background(chrome.border.swiftUIColor)
    }
}

private struct FixtureFileTree: Sendable {
    private let entries: [FileTreeView.Entry] = [
        entry("Sources", kind: .directory),
        entry("docs", kind: .directory),
        entry("README.md"),
        entry("Sources/Panel.swift", staged: .modified, unstaged: .modified),
        entry("Sources/PanelSearch.swift", unstaged: .untracked),
        entry("Sources/Workspace.swift", staged: .added),
        entry("docs/files.md", staged: .renamed(from: RepoPath(rawValue: "docs/sidebar.md"))),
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
