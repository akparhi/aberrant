import ResonantCore
import SwiftUI

public struct PRCodeView: View {
    private let files: [PullRequestFile]
    private let hasMore: Bool
    private let onSelect: (PullRequestFile) -> Void
    private let onSetViewed: (PullRequestFile, Bool) -> Void
    private let onLoadMore: () -> Void
    @Environment(\.chromeTheme) private var chrome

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
        VStack(alignment: .leading, spacing: 0) {
            Text("Files (\(files.count))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
            divider

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if files.isEmpty && !hasMore {
                        Text("No changed files")
                            .font(.callout)
                            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                            .padding(.vertical, 8)
                    }
                    ForEach(files) { file in
                        fileRow(file)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }

            if hasMore {
                divider
                Button("Load more files", action: onLoadMore)
                    .controlSize(.small)
                    .padding(8)
                    .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private var divider: some View {
        Rectangle()
            .fill(chrome.border.swiftUIColor)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private func fileRow(_ file: PullRequestFile) -> some View {
        let path = file.path.rawValue
        return HStack(spacing: 12) {
            Button {
                onSelect(file)
            } label: {
                Text(verbatim: path)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(path)
            .accessibilityHint("Opens the diff")

            Toggle(isOn: Binding(get: { file.isViewed }, set: { onSetViewed(file, $0) })) {
                Text("Viewed")
                    .font(.caption)
            }
            .toggleStyle(.checkbox)
            .controlSize(.small)
            .fixedSize()
            .accessibilityLabel("Viewed: \(path)")
        }
    }
}
