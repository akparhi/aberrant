import AppKit
import ResonantEditor
import SwiftUI

extension GalleryScene {
    static let editorSyntaxScenes = [
        GalleryScene("editor-syntax", size: CGSize(width: 740, height: 320)) { theme in
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    SyntaxSample(name: "Project.swift", source: "struct Project {\n    let name = \"Resonant\"\n}", theme: theme)
                    SyntaxSample(name: "project.ts", source: "export const project = 'Resonant';\n// Native workspace", theme: theme)
                }
                GridRow {
                    SyntaxSample(name: "project.json", source: "{\n    \"name\": \"Resonant\",\n    \"tabs\": 3\n}", theme: theme)
                    SyntaxSample(name: "README.md", source: "# Resonant\n\nA native workspace.", theme: theme)
                }
            }
            .padding(12)
            .background(theme.chrome.background.swiftUIColor)
        },
    ]
}

private struct SyntaxSample: View {
    let name: String
    let source: String
    let theme: GalleryTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.callout.weight(.semibold))
            Text(highlightedSource())
                .font(.system(size: 14, design: .monospaced))
                .textSelection(.enabled)
        }
        .foregroundStyle(theme.chrome.foreground.swiftUIColor)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(theme.syntax.background.swiftUIColor)
    }

    private func highlightedSource() -> AttributedString {
        let storage = NSTextStorage(string: source)
        let fileExtension = URL(fileURLWithPath: name).pathExtension
        Highlighter(fileExtension: fileExtension)?.apply(to: storage, theme: theme.syntax)
        let text = source as NSString
        let range = NSRange(location: 0, length: storage.length)
        var result = AttributedString()
        storage.enumerateAttribute(.foregroundColor, in: range) { value, range, _ in
            var run = AttributedString(text.substring(with: range))
            if let color = value as? NSColor { run.foregroundColor = Color(nsColor: color) }
            result.append(run)
        }
        return result
    }
}
