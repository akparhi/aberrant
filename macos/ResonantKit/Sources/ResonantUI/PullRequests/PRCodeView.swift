import ResonantCore
import SwiftUI

public struct PRCodeView: View {
    private let files: [PullRequestFile]
    private let hasMore: Bool
    private let onSelect: (PullRequestFile) -> Void
    private let onSetViewed: (PullRequestFile, Bool) -> Void
    private let onLoadMore: () -> Void

    public init(
        files: [PullRequestFile],
        hasMore: Bool,
        onSelect: @escaping (PullRequestFile) -> Void,
        onSetViewed: @escaping (PullRequestFile, Bool) -> Void,
        onLoadMore: @escaping () -> Void
    ) {
        self.files = files
        self.hasMore = hasMore
        self.onSelect = onSelect
        self.onSetViewed = onSetViewed
        self.onLoadMore = onLoadMore
    }

    public var body: some View {
        VStack(alignment: .leading) {
            ForEach(files) { file in
                Text(verbatim: file.path.rawValue)
            }
        }
    }
}
