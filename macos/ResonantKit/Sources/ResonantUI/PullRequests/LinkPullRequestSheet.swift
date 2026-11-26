import ResonantCore
import SwiftUI

public struct LinkPullRequestSheet: View {
    private let url: String
    private let onURLChange: (String) -> Void
    private let onLink: (URL) -> Void
    private let onCancel: () -> Void
    @Environment(\.chromeTheme) private var chrome
    @FocusState private var urlFocused: Bool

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
        let input = Input(url)
        let link = input.link
        let submit = {
            if let link { onLink(link) }
        }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Link pull request")
                .textStyle(.bodyStrong)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                TextField(
                    "Pull request URL", text: Binding(get: { url }, set: onURLChange),
                    prompt: Text("https://github.com/owner/repo/pull/123")
                )
                .textFieldStyle(.roundedBorder)
                .focused($urlFocused)
                .onSubmit(submit)
                if case .invalid = input {
                    Text("Enter a pull request URL, not an issue or repository URL.")
                        .textStyle(.caption)
                        .foregroundStyle(chrome.danger.swiftUIColor)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Link", action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(input.link == nil)
            }
        }
        .padding(20)
        .frame(idealWidth: 420)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .tint(chrome.accent.swiftUIColor)
        .background(chrome.raised.swiftUIColor)
        .onAppear { urlFocused = true }
    }

    enum Input: Equatable {
        case empty
        case invalid
        case valid(URL)

        init(_ text: String) {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                self = .empty
            } else if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https", PullRequestRef(parsing: text) != nil {
                self = .valid(url)
            } else {
                self = .invalid
            }
        }

        var link: URL? {
            if case let .valid(url) = self { return url }
            return nil
        }
    }
}
