import SwiftUI

public struct LinkPullRequestSheet: View {
    private let url: String
    private let onURLChange: (String) -> Void
    private let onLink: (URL) -> Void
    private let onCancel: () -> Void

    public init(
        url: String,
        onURLChange: @escaping (String) -> Void,
        onLink: @escaping (URL) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.url = url
        self.onURLChange = onURLChange
        self.onLink = onLink
        self.onCancel = onCancel
    }

    public var body: some View {
        Text(verbatim: url.isEmpty ? "Pull request URL" : url)
    }
}
