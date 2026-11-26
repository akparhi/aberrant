import ResonantCore
import ResonantEditor
import SwiftUI

extension GalleryScene {
    static let fileTabScenes: [GalleryScene] = [
        GalleryScene("file-tab", size: CGSize(width: 620, height: 580)) { theme in
            FileTabGallery(theme: theme)
        },
    ]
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
