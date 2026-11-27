import AberrantMarkdown
import SwiftUI

extension GalleryScene {
    /// Opens with the PR description from frame UogPC, so its first blocks line up with the mock.
    static let markdownScenes = [GalleryScene("markdown", size: CGSize(width: 320, height: 590)) { theme in
        MarkdownView(markdown: markdownSample, chrome: theme.chrome)
            .textStyle(.body)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.chrome.surface.swiftUIColor)
    }]

    private static let markdownSample = """
        Adds a third right-panel mode for pull requests linked to the active session. One PR opens as a surface with Summary and Code tabs.

        - Merge asks twice before it lands
        - New pushes pin the view until you reload

        ## What changed

        This change reports checks for the **linked pull request**. Run `gh pr checks` before merge.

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
