import AppKit
import ResonantCore
import SwiftUI

extension GalleryScene {
    static let diffSplitScenes: [GalleryScene] = [
        GalleryScene("diff-split", size: CGSize(width: 900, height: 420)) { _ in
            SplitDiffView(diff: splitDiffFixture, old: headSide, new: workingTreeSide)
        },
        GalleryScene("diff-split-scrolled", size: CGSize(width: 900, height: 420)) { theme in
            ScrolledSplitDiff(diff: splitDiffFixture, theme: theme)
        },
    ]

    private static let splitDiffFixture: GitDiff = {
        let path = RepoPath(rawValue: "Sources/Rules.swift")
        let hunks = (0..<100).map { index in
            let start = index * 60 + 1
            let context = (0..<44).map { line in
                GitDiffLine(.context, "    let rule\(start + line) = Rule(enabled: true)")
            }
            let changes = [
                GitDiffLine(.deletion, "    let retries = 1"),
                GitDiffLine(.deletion, "    let timeout = 5"),
                GitDiffLine(.addition, "    let retries = 3"),
                GitDiffLine(.addition, "    let timeout = 10"),
                GitDiffLine(.addition, "    let backoff = 2"),
                GitDiffLine(.addition, "    let jitter = true"),
            ]
            let pivot = index == 0 ? 2 : 40
            return GitDiffHunk(
                oldLines: start..<(start + 46), newLines: start..<(start + 48),
                heading: "struct Policy\(index + 1)",
                lines: Array(context.prefix(pivot)) + changes + context.dropFirst(pivot)
            )
        }
        return GitDiff(oldPath: path, newPath: path, content: .text(hunks))
    }()
}

private let headSide = SplitDiffSide("HEAD", detail: .commit("a1f3c09"))
private let workingTreeSide = SplitDiffSide("Working tree", detail: .note("unsaved changes"))

private struct ScrolledSplitDiff: NSViewRepresentable {
    let diff: GitDiff
    let theme: GalleryTheme

    func makeNSView(context: Context) -> NSView {
        let view = SplitDiffView(diff: diff, old: headSide, new: workingTreeSide)
            .frame(width: 900, height: 540)
            .environment(\.chromeTheme, theme.chrome)
            .environment(\.colorScheme, .dark)
        let document = NSHostingView(rootView: view)
        document.frame.size = CGSize(width: 900, height: 540)
        let viewport = NSClipView(frame: CGRect(x: 0, y: 0, width: 900, height: 420))
        viewport.drawsBackground = false
        viewport.documentView = document
        viewport.scroll(to: CGPoint(x: 0, y: document.isFlipped ? 120 : 0))
        return viewport
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
