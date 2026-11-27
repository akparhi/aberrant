import AberrantCore
import SwiftUI

extension GalleryScene {
    static let pullRequestScenes: [GalleryScene] = [
        GalleryScene("pr-stubs", size: CGSize(width: 900, height: 670)) { _ in PullRequestGallery() },
    ]
}

private struct PullRequestGallery: View {
    @Environment(\.chromeTheme) private var chrome
    private let open = PullRequestFixtures.open
    private let draft = PullRequestFixtures.draft
    private let large = PullRequestFixtures.large

    var body: some View {
        let request = open.pullRequest
        let draftRequest = draft.pullRequest
        let requests = [request, draftRequest, PullRequestFixtures.merged.pullRequest]
        let links = requests.compactMap { item -> PullRequestLink? in
            let ref = item.summary.ref
            guard let url = URL(string: "https://\(ref.host)/\(ref.repo)/pull/\(ref.number)") else { return nil }
            let source: LinkSource = switch item.summary.state {
            case .open: .agent
            case .draft: .branch
            case .merged, .closed: .manual
            }
            return PullRequestLink(ref: ref, url: url, source: source)
        }
        let requestsByRef = Dictionary(uniqueKeysWithValues: requests.map { ($0.summary.ref, $0) })
        Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                card("PR list") {
                    PRListView(links: links, requests: requestsByRef, onSelect: { _ in }, onLink: {})
                }
                card("Link sheet") {
                    LinkPullRequestSheet(url: links.first?.url.absoluteString ?? "", onURLChange: { _ in }, onLink: { _ in }, onCancel: {})
                }
                card("State and chip") {
                    HStack {
                        ForEach([request, draftRequest, PullRequestFixtures.merged.pullRequest, PullRequestFixtures.closed.pullRequest], id: \.summary.ref) {
                            PRStateIcon(state: $0.summary.state)
                        }
                    }
                    PRChipView(requests: requests, onSelect: { _ in })
                }
            }
            GridRow {
                card("Changes header") {
                    ChangesPRHeaderView(request: request, onSelect: {}, onOpenOnGitHub: {})
                }
                card("Viewer and PR header") {
                    PRViewerView(request: request, onOpenOnGitHub: {}, onPopOut: {})
                    PRHeadBanner(hasNewCommits: true, onReload: {})
                }
                card("PR tab") {
                    PRTabView {
                        PRFileDiffHeader(file: PRCodeMockFixture.files[0], fileNumber: 1, fileCount: PRCodeMockFixture.files.count, viewedCount: 3)
                    } files: {
                        PRCodeView(files: PRCodeMockFixture.files, hasMore: false, onSelect: { _ in }, onSetViewed: { _, _ in }, onLoadMore: {})
                    } diff: {
                        PRFileDiffView(file: PRCodeMockFixture.files[0], patch: .text(PRCodeMockFixture.projectRowPatch))
                    }
                    .frame(height: 200)
                }
            }
            GridRow {
                card("Summary and markdown") {
                    PRSummaryView(markdown: request.body)
                }
                card("Checks") {
                    PRChecksView(checks: request.checks, onFix: { _ in })
                }
                card("Conversation") {
                    PRConversationView(comments: open.comments, onSubmit: { _ in })
                }
            }
            GridRow {
                card("Code") {
                    PRCodeView(
                        files: Array(large.files.prefix(4)), hasMore: true, onSelect: { _ in },
                        onSetViewed: { _, _ in }, onLoadMore: {}
                    )
                }
                card("File diff") {
                    if let file = large.files.first {
                        PRFileDiffView(file: file, patch: .unavailable(.binary))
                    }
                }
                card("PR actions") {
                    PRActionsView(request: request, onApprove: { _ in }, onMerge: { _, _ in }, onReadyForReview: {})
                    MergeButton(settings: request.mergeSettings, onConfirm: { _ in })
                    InlineConfirm(title: "Confirm squash?", onConfirm: {}, onCancel: {})
                    PRActionsView(request: draftRequest, onApprove: { _ in }, onMerge: { _, _ in }, onReadyForReview: {})
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .textStyle(.groupLabel)
                .foregroundStyle(chrome.accent.swiftUIColor)
            content().textStyle(.secondary)
        }
        .padding(10)
        .frame(width: 282, alignment: .topLeading)
        .background(chrome.selection.swiftUIColor, in: RoundedRectangle(cornerRadius: 6))
    }
}
