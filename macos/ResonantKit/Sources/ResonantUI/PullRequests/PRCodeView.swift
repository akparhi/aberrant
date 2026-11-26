import ResonantCore
import SwiftUI

public struct PRCodeView: View {
    private let files: [PullRequestFile]
    private let hasMore: Bool
    private let selected: RepoPath?
    private let fileCount: Int
    private let onSelect: (PullRequestFile) -> Void
    private let onSetViewed: (PullRequestFile, Bool) -> Void
    private let onLoadMore: () -> Void
    @Environment(\.chromeTheme) private var chrome

    /// `fileCount` is the PR's total, which exceeds `files.count` while pages remain to load.
    public init(
        files: [PullRequestFile],
        hasMore: Bool,
        selected: RepoPath? = nil,
        fileCount: Int? = nil,
        onSelect: @escaping (PullRequestFile) -> Void,
        onSetViewed: @escaping (PullRequestFile, Bool) -> Void,
        onLoadMore: @escaping () -> Void
    ) {
        self.files = files
        self.hasMore = hasMore
        self.selected = selected
        self.fileCount = fileCount ?? files.count
        self.onSelect = onSelect
        self.onSetViewed = onSetViewed
        self.onLoadMore = onLoadMore
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Files")
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("\(files.filter(\.isViewed).count) / \(fileCount) viewed")
                    .font(.system(size: 11))
            }
            .foregroundStyle(chrome.faintForeground.swiftUIColor)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .padding(.top, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if files.isEmpty && !hasMore {
                        Text("No changed files")
                            .font(.system(size: 12))
                            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                    }
                    ForEach(files) { file in
                        fileRow(file)
                    }
                    if hasMore {
                        Button("Load more files", action: onLoadMore)
                            .buttonStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.surface.swiftUIColor)
    }

    private func fileRow(_ file: PullRequestFile) -> some View {
        let path = file.path.rawValue
        let isSelected = file.path == selected
        return HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { file.isViewed }, set: { onSetViewed(file, $0) })) {
                Text("Viewed")
            }
            .toggleStyle(ViewedTickStyle())
            .accessibilityLabel("Viewed: \(path)")

            Button {
                onSelect(file)
            } label: {
                HStack(spacing: 8) {
                    Text(verbatim: file.path.directoryAndName.name)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle((isSelected ? chrome.strongForeground : chrome.foreground).swiftUIColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    PRLineCounts(additions: file.additions, deletions: file.deletions, size: 10.5)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(path)
            .accessibilityLabel(path)
            .accessibilityHint("Opens the diff")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(isSelected ? chrome.selection.swiftUIColor : .clear)
    }
}

private struct ViewedTickStyle: ToggleStyle {
    @Environment(\.chromeTheme) private var chrome

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 10, height: 10)
                .frame(width: 13, height: 13)
                .foregroundStyle((configuration.isOn ? chrome.success : chrome.faintForeground).swiftUIColor)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "Viewed" : "Not viewed")
    }
}

/// The `+N −N` pair beside a PR file, in the mock's monospaced digits.
struct PRLineCounts: View {
    let additions: Int
    let deletions: Int
    let size: CGFloat
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: "+\(additions)").foregroundStyle(chrome.success.swiftUIColor)
            Text(verbatim: "−\(deletions)").foregroundStyle(chrome.danger.swiftUIColor)
        }
        .font(.system(size: size, design: .monospaced))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(additions) additions, \(deletions) deletions")
    }
}

extension RepoPath {
    /// Splits after the last slash: `Sources/Sidebar/ProjectRow.swift` gives `("Sources/Sidebar/", "ProjectRow.swift")`.
    var directoryAndName: (directory: String, name: String) {
        guard let slash = rawValue.lastIndex(of: "/") else { return ("", rawValue) }
        let nameStart = rawValue.index(after: slash)
        return (String(rawValue[..<nameStart]), String(rawValue[nameStart...]))
    }
}
