import ResonantCore
import ResonantEditor
import SwiftUI

extension GalleryScene {
    static let fileTabScenes: [GalleryScene] = [
        GalleryScene("file-tab", size: CGSize(width: 860, height: 600)) { theme in
            FileTabView(document: FileTabFixture.projectRow, status: .clean, onOpenExternally: { _ in }, editor: {
                EditorView(text: .constant(FileTabFixture.projectRow.text), theme: deriveSyntax(from: theme.terminal),
                           viewState: .constant(FileTabFixture.cursorOnLine9), fileExtension: "swift")
            })
        },
        GalleryScene("file-tab-states", size: CGSize(width: 620, height: 580)) { theme in
            FileTabGallery(theme: theme)
        },
    ]
}

/// The file the s0vi9 mock opens, with the cursor on its highlighted line 9.
private enum FileTabFixture {
    static let projectRow = DocumentSnapshot(
        url: URL(fileURLWithPath: "/project/macos/Sources/Sidebar/ProjectRow.swift"),
        text: """
            import SwiftUI

            struct ProjectRow: View {
              let project: Project
              let isSelected: Bool

              var body: some View {
                HStack(spacing: 10) {
                  ProjectIcon(project, size: 16)
                  VStack(alignment: .leading) {
                    Text(project.name)
                    HStack(spacing: 6) {
                      StatusLine(project)
                      if let pr = project.pr {
                        PRChip(pr)
                      }
                    }
                  }
                }
                .overlay(alignment: .leading) {
                  indicator
                }
              }

              // 3 pt capsule, inset 4 pt
              private var indicator: some View {
                Capsule()
                  .frame(width: 3)
                  .padding(.vertical, 4)
                  .opacity(isSelected ? 1 : 0)
              }
            }

            """,
        version: DocumentVersion("gallery")
    )

    static var cursorOnLine9: EditorViewState {
        let text = projectRow.text as NSString
        let line9 = text.range(of: "      ProjectIcon")
        return EditorViewState(selection: NSRange(location: line9.location, length: 0))
    }
}

private struct FileTabGallery: View {
    let theme: GalleryTheme

    private let document = DocumentSnapshot(
        url: URL(fileURLWithPath: "/project/Sources/ProjectRow.swift"),
        text: "import SwiftUI\n\nstruct ProjectRow: View {\n    var body: some View { Text(\"Project\") }\n}",
        version: DocumentVersion("gallery")
    )

    var body: some View {
        VStack(spacing: 12) {
            example("Clean", status: .clean, text: document.text)
            example("Unsaved", status: .unsaved, text: draft)
            example("Conflict", status: .conflict(keepDraft: {}, useDiskVersion: {}), text: draft)
        }
        .padding(12)
        .background(theme.chrome.surface.swiftUIColor)
    }

    private var draft: String {
        document.text.replacingOccurrences(of: "Text(\"Project\")", with: "Text(\"Current project\")")
    }

    private func example(_ title: LocalizedStringKey, status: FileTabView<FileTabFixtureEditor>.Status, text: String)
        -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.chrome.mutedForeground.swiftUIColor)
            FileTabView(document: document, status: status, onOpenExternally: { _ in }, editor: {
                FileTabFixtureEditor(text: .constant(text), theme: theme.syntax, viewState: .constant(.init()))
            })
        }
    }
}

private struct FileTabFixtureEditor: EditorInterface {
    @Binding private var text: String
    private let theme: SyntaxTheme

    init(text: Binding<String>, theme: SyntaxTheme, viewState: Binding<EditorViewState>) {
        _text = text
        self.theme = theme
    }

    var body: some View {
        Text(text)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(theme.foreground.swiftUIColor)
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.background.swiftUIColor)
    }
}
