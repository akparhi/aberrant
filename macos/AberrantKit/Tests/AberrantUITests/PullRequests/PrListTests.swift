import AppKit
import AberrantCore
import AberrantUI
import Testing

@MainActor
struct PrListTests {
    private let rowHeight = 90

    @Test(arguments: GalleryTheme.allCases)
    func onlyTheSelectedRowTakesTheSelectionFill(theme: GalleryTheme) throws {
        let plain = try rowFills(selecting: nil, theme: theme)
        let selected = try rowFills(selecting: 1, theme: theme)

        #expect(selected[0] == plain[0], "an unselected row keeps the surface")
        #expect(selected[1] != plain[1], "the selected row changes fill")
        #expect(selected[1].brightness > plain[1].brightness, "the selection fill is lighter than the surface")
    }

    /// The colour near each row's bottom-right corner, clear of text and the badge.
    private func rowFills(selecting index: Int?, theme: GalleryTheme) throws -> [NSColor] {
        let requests = [PullRequestFixtures.open.pullRequest, PullRequestFixtures.draft.pullRequest]
        let links = try requests.map { request in
            let ref = request.summary.ref
            return PullRequestLink(ref: ref, url: try #require(URL(string: "https://\(ref.host)/\(ref.repo)/pull/\(ref.number)")), source: .agent)
        }
        let byRef = Dictionary(uniqueKeysWithValues: requests.map { ($0.summary.ref, $0) })
        let selected = index.map { links[$0].ref }
        let scene = GalleryScene("pr-list-selected", size: CGSize(width: 320, height: 2 * CGFloat(rowHeight))) { _ in
            PRListView(links: links, requests: byRef, selected: selected, onSelect: { _ in }, onLink: {})
        }
        let bitmap = try #require(NSBitmapImageRep(data: GalleryRenderer.png(for: scene, theme: theme)))
        let scale = bitmap.pixelsHigh / (2 * rowHeight)
        return try (0..<2).map { row in
            try #require(bitmap.colorAt(x: bitmap.pixelsWide - 3 * scale, y: ((row + 1) * rowHeight - 6) * scale)?.usingColorSpace(.sRGB))
        }
    }
}

private extension NSColor {
    var brightness: CGFloat { redComponent + greenComponent + blueComponent }
}
