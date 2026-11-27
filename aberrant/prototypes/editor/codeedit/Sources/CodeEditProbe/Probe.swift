import AppKit
import CodeEditLanguages
import CodeEditSourceEditor
import ProbeSupport

@main struct CodeEditProbe {
    @MainActor static func main() {
        Probe("CodeEdit", hasFindMenu: false) { text, url, palette, notes, plain in
            let normal = EditorTheme.Attribute(color: palette.text)
            let string = EditorTheme.Attribute(color: palette.string)
            let number = EditorTheme.Attribute(color: palette.number)
            let theme = EditorTheme(
                text: normal, insertionPoint: palette.text, invisibles: normal,
                background: palette.background, lineHighlight: palette.currentLine, selection: palette.selection,
                keywords: .init(color: palette.keyword), commands: normal, types: normal, attributes: normal,
                variables: normal, values: number, numbers: number, strings: string, characters: string,
                comments: .init(color: palette.comment)
            )
            let controller = TextViewController(
                string: text, language: plain ? .default : .detectLanguageFrom(url: url),
                configuration: SourceEditorConfiguration(
                    appearance: .init(theme: theme, font: palette.font, wrapLines: notes),
                    peripherals: .init(showGutter: !notes, showMinimap: false, showFoldingRibbon: false)
                ),
                cursorPositions: []
            )
            return Editor(controller: controller, input: controller.textView,
                          text: { controller.text }, select: { controller.setCursorPositions([.init(range: $0)]) },
                          find: nil)
        }.run()
    }
}
