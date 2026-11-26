import ResonantCore
import SwiftUI

public struct PRViewerView: View {
    public enum Section: CaseIterable, Hashable {
        case summary, code
    }

    public struct Content {
        fileprivate let section: (Section) -> AnyView
        fileprivate let banner: () -> AnyView
        fileprivate let footer: () -> AnyView

        public init<Pane: View, Banner: View, Footer: View>(
            @ViewBuilder section: @escaping (Section) -> Pane,
            @ViewBuilder banner: @escaping () -> Banner,
            @ViewBuilder footer: @escaping () -> Footer
        ) {
            self.section = { AnyView(section($0)) }
            self.banner = { AnyView(banner()) }
            self.footer = { AnyView(footer()) }
        }
    }

    @Environment(\.chromeTheme) private var chrome
    @State private var selection: Section
    private let request: PullRequest
    private let onOpenOnGitHub: () -> Void
    private let onPopOut: () -> Void
    private let content: Content

    public init(
        request: PullRequest,
        onOpenOnGitHub: @escaping () -> Void,
        onPopOut: @escaping () -> Void
    ) {
        self.init(request: request, onOpenOnGitHub: onOpenOnGitHub, onPopOut: onPopOut, content: Content { section in
            switch section {
            case .summary:
                PRSummaryView(markdown: request.body)
                PRChecksView(checks: request.checks)
            case .code:
                Text(request.changes.fileCount == 0 ? "No changed files" : "Changed files unavailable")
            }
        } banner: {
            EmptyView()
        } footer: {
            EmptyView()
        })
    }

    public init(
        request: PullRequest,
        onOpenOnGitHub: @escaping () -> Void,
        onPopOut: @escaping () -> Void,
        initialSection: Section = .summary,
        content: Content
    ) {
        self.request = request
        self.onOpenOnGitHub = onOpenOnGitHub
        self.onPopOut = onPopOut
        self.content = content
        _selection = State(initialValue: initialSection)
    }

    public var body: some View {
        VStack(spacing: 0) {
            PRHeaderView(request: request, onOpenOnGitHub: onOpenOnGitHub, onPopOut: onPopOut)
            rule
            HStack(spacing: 18) {
                ForEach(Section.allCases, id: \.self) { section in
                    tab(section)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            rule
            content.banner()
            ZStack {
                pane(.summary)
                    .opacity(selection == .summary ? 1 : 0)
                    .allowsHitTesting(selection == .summary)
                    .disabled(selection != .summary)
                    .accessibilityHidden(selection != .summary)
                if selection == .code {
                    pane(.code)
                }
            }
            content.footer()
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private func pane(_ section: Section) -> some View {
        ScrollView {
            content.section(section)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var rule: some View {
        Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
    }

    private func tab(_ section: Section) -> some View {
        let selected = selection == section
        return Button {
            selection = section
        } label: {
            HStack(spacing: 6) {
                Text(section == .summary ? "Summary" : "Code")
                    .fontWeight(selected ? .medium : .regular)
                if section == .code {
                    Text(request.changes.fileCount, format: .number)
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .padding(.horizontal, 5)
                        .background(chrome.raised.swiftUIColor, in: .rect(cornerRadius: 4))
                        .accessibilityLabel("\(request.changes.fileCount) changed files")
                }
            }
            .font(.system(size: 12))
            .foregroundStyle((selected ? chrome.foreground : chrome.mutedForeground).swiftUIColor)
            .frame(height: 30)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if selected {
                    Rectangle().fill(chrome.accent.swiftUIColor).frame(height: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
