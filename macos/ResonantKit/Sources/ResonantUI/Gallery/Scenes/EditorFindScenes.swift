import ResonantEditor
import SwiftUI

extension GalleryScene {
    static let editorFindScenes: [GalleryScene] = [
        GalleryScene("editor-find", size: CGSize(width: 540, height: 346)) { theme in
            VStack(alignment: .leading, spacing: 12) {
                EditorFindExample(theme: theme, title: "Matches", query: "project")
                EditorFindExample(theme: theme, title: "No match", query: "workspace")
                EditorFindExample(theme: theme, title: "Wrapped search", query: "project", wrapped: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.chrome.background.swiftUIColor)
        },
    ]
}

private struct EditorFindExample: View {
    private static let document = "let project = Project(name: name)\nopen(project)"

    let theme: GalleryTheme
    let title: String
    @State private var search: EditorFind
    @State private var selection: NSRange?
    @State private var showingFind = true

    init(theme: GalleryTheme, title: String, query: String, wrapped: Bool = false) {
        self.theme = theme
        self.title = title
        var search = EditorFind()
        search.search(query, in: Self.document)
        if wrapped { search.move(.previous) }
        _search = State(initialValue: search)
        _selection = State(initialValue: search.currentMatch)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.chrome.mutedForeground.swiftUIColor)
            VStack(alignment: .leading, spacing: 0) {
                if showingFind {
                    FindBar(
                        search: $search, document: Self.document, theme: theme.chrome,
                        onMatch: { selection = $0 },
                        onClose: {
                            showingFind = false
                            selection = nil
                        }
                    )
                }
                Text(documentPreview)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(theme.syntax.foreground.swiftUIColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(theme.syntax.background.swiftUIColor)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(theme.chrome.border.swiftUIColor) }
        }
    }

    private var documentPreview: AttributedString {
        var preview = AttributedString(Self.document)
        guard let selection, let range = Range(selection, in: Self.document),
              let start = AttributedString.Index(range.lowerBound, within: preview),
              let end = AttributedString.Index(range.upperBound, within: preview)
        else { return preview }
        preview[start..<end].backgroundColor = theme.chrome.accent.swiftUIColor
        preview[start..<end].foregroundColor = theme.chrome.surface.swiftUIColor
        return preview
    }
}
