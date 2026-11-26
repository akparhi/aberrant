import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prListScenes: [GalleryScene] = [
        GalleryScene("pr-list", size: CGSize(width: 320, height: 256)) { _ in
            let fixtures: [(PullRequest, LinkSource)] = [
                (PullRequestFixtures.open.pullRequest, .agent),
                (PullRequestFixtures.draft.pullRequest, .branch),
                (PullRequestFixtures.merged.pullRequest, .manual),
            ]
            let links = fixtures.compactMap { request, source -> PullRequestLink? in
                let ref = request.summary.ref
                guard let url = URL(string: "https://\(ref.host)/\(ref.repo)/pull/\(ref.number)") else { return nil }
                return PullRequestLink(ref: ref, url: url, source: source)
            }
            let requests = Dictionary(uniqueKeysWithValues: fixtures.map { ($0.0.summary.ref, $0.0) })
            PRListView(links: links, requests: requests, onSelect: { _ in }, onLink: {})
        },
    ]
}
