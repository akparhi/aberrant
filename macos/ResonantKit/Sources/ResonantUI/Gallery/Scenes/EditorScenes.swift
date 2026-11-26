import ResonantCore
import ResonantEditor
import SwiftUI

extension GalleryScene {
    static let editorScenes = [
        GalleryScene("editor", size: CGSize(width: 880, height: 490)) { theme in
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    EditorFixture("Project.swift", text: """
                        import Foundation

                        struct Project {
                            let name: String
                            let root: URL
                        }
                        """, theme: theme)
                    EditorFixture("project.ts", text: """
                        export interface Project {
                          name: string;
                          root: URL;
                        }

                        export const active = 'resonant';
                        """, theme: theme)
                }
                GridRow {
                    EditorFixture("project.json", text: """
                        {
                          "name": "resonant",
                          "editor": {
                            "lineNumbers": true
                          }
                        }
                        """, theme: theme)
                    EditorFixture("README.md", text: """
                        # Resonant

                        A native workspace for your projects.

                        - Open a file to edit it.
                        - Save it with the File menu.
                        """, theme: theme)
                }
            }
            .padding(12)
            .background(theme.chrome.background.swiftUIColor)
        },
    ]
}

private struct EditorFixture: View {
    let name: String
    let text: String
    let theme: GalleryTheme

    init(_ name: String, text: String, theme: GalleryTheme) {
        self.name = name
        self.text = text
        self.theme = theme
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.callout.weight(.semibold)).foregroundStyle(theme.chrome.foreground.swiftUIColor)
            EditorView(text: .constant(text), theme: deriveSyntax(from: theme.terminal),
                       viewState: .constant(EditorViewState()), fileExtension: URL(fileURLWithPath: name).pathExtension)
                .environment(\.editorChrome, theme.chrome)
                .environment(\.editorFonts, EditorFonts(text: TextStyle.code.nsFont, gutter: TextStyle.gutter.nsFont))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
