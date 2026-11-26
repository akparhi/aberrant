import ResonantCore
import SwiftUI

public struct PRFileDiffView: View {
    private let content: Content
    @Environment(\.chromeTheme) private var chrome

    public init(
        file: PullRequestFile,
        patch: PullRequestPatch
    ) {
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
        Group {
            switch content {
            case .diff(let diff):
                DiffTextView(diff: diff)
            case .message(let message):
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.background.swiftUIColor)
    }

    private enum Content {
        case diff(GitDiff)
        case message(LocalizedStringKey)
    }
}

/// The full-width row above a PR file's diff: icon, directory, name, line counts and the reader's place in the PR.
public struct PRFileDiffHeader: View {
    private let file: PullRequestFile
    private let fileNumber: Int
    private let fileCount: Int
    private let viewedCount: Int
    @Environment(\.chromeTheme) private var chrome

    /// `fileNumber` is 1-based.
    public init(file: PullRequestFile, fileNumber: Int, fileCount: Int, viewedCount: Int) {
        self.file = file
        self.fileNumber = fileNumber
        self.fileCount = fileCount
        self.viewedCount = viewedCount
    }

    public var body: some View {
        let (directory, name) = file.path.directoryAndName
        HStack(spacing: 8) {
            Image(systemName: "doc.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 14, height: 14)
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                if !directory.isEmpty {
                    Text(verbatim: directory)
                        .font(.system(size: 12.5))
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                        .truncationMode(.head)
                }
                Text(verbatim: name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(chrome.strongForeground.swiftUIColor)
                    .layoutPriority(1)
            }
            .lineLimit(1)
            .help(file.path.rawValue)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            PRLineCounts(additions: file.additions, deletions: file.deletions, size: 11.5)
            Text("\(fileNumber) of \(fileCount) files · \(viewedCount) viewed")
                .font(.system(size: 11.5))
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .overlay(alignment: .bottom) {
            Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
        }
        .background(chrome.background.swiftUIColor)
    }
}
