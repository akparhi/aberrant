import ResonantMarkdown
import SwiftUI

extension GalleryScene {
    static let markdownScenes = [GalleryScene("markdown", size: CGSize(width: 360, height: 590)) { theme in
        MarkdownView(markdown: markdownSample)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(theme.chrome.foreground.swiftUIColor)
            .tint(theme.chrome.accent.swiftUIColor)
            .background(theme.chrome.surface.swiftUIColor)
    }]

    private static let markdownSample = """
        # PR checks

        This change reports checks for the **linked pull request**.

        ## What changed

        - Show the check name and status.
        - Keep the viewer pinned to the loaded commit.

        | Check | Status |
        | --- | --- |
        | Build | Passed |
        | Tests | Pending |

        ```sh
        gh pr checks 1287
        ```

        - [x] Verify the build
        - [ ] Re-run the tests

        ![Screenshot of the checks panel](https://example.invalid/checks.png)
        """
}
