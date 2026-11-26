import ResonantCore
import SwiftUI

public struct PRFileDiffView: View {
    private let file: PullRequestFile
    private let content: Content
    @Environment(\.chromeTheme) private var chrome

    public init(
        file: PullRequestFile,
        patch: PullRequestPatch
    ) {
        self.file = file
        switch patch {
        case .text(let text):
            let oldPath: RepoPath? = switch file.status {
            case .added: nil
            case .renamed(let from): from
            case .deleted, .modified: file.path
            }
            let newPath = file.status == .deleted ? nil : file.path
            do {
                let diff = try UnifiedDiffParser.parseFragment(text, oldPath: oldPath, newPath: newPath)
                content = .diff(diff)
            } catch {
                content = .message("Diff unavailable")
            }
        case .unavailable(.binary):
            content = .message("Binary file")
        case .unavailable(.truncated):
            content = .message("Diff truncated")
        case .unavailable(.oversize):
            content = .message("Diff too large")
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: file.path.rawValue)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(chrome.foreground.swiftUIColor)
                .background(chrome.surface.swiftUIColor)
                .accessibilityAddTraits(.isHeader)

            switch content {
            case .diff(let diff):
                DiffTextView(diff: diff)
            case .message(let message):
                Text(message)
                    .font(.caption)
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .background(chrome.background.swiftUIColor)
    }

    private enum Content {
        case diff(GitDiff)
        case message(LocalizedStringKey)
    }
}
