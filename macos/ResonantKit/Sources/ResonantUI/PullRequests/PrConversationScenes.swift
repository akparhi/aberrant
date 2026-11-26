import Foundation
import ResonantCore
import SwiftUI

extension GalleryScene {
    static let prConversationScenes: [GalleryScene] = [
        GalleryScene("pr-conversation", size: CGSize(width: 320, height: 520)) { _ in
            PRConversationGallery()
        },
    ]
}

private struct PRConversationGallery: View {
    private static let request = PullRequestFixtures.open.pullRequest
    private static let thread: [PullRequestComment] = {
        let examples = PullRequestFixtures.open.comments
        let start = examples[0].createdAt
        return (0..<100).map { index in
            let example = examples[index % examples.count]
            return PullRequestComment(
                id: "gallery-\(index)", author: example.author, body: example.body,
                createdAt: start.addingTimeInterval(Double(index) * 3_600), verdict: example.verdict
            )
        }
    }()

    @Environment(\.chromeTheme) private var chrome
    @State private var comments = thread
    @State private var service = FakePullRequestService(fixtures: [.init(pullRequest: request, comments: thread)])

    var body: some View {
        ScrollView {
            PRConversationView(comments: comments) { body in
                Task {
                    if let posted = try? await service.comment(on: Self.request.summary.ref, body: body) {
                        comments.append(posted)
                    }
                }
            }
            .padding(12)
        }
        .background(chrome.surface.swiftUIColor)
    }
}
