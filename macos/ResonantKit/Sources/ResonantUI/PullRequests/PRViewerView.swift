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
                VStack(alignment: .leading, spacing: 14) {
                    PRSummaryView(markdown: request.body)
                    PRChecksView(checks: request.checks)
                }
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
            HStack(spacing: 18) {
                ForEach(Section.allCases, id: \.self) { section in
                    tab(section)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 32)
            .padding(.horizontal, 12)
            .background(alignment: .top) { rule }
            .background(alignment: .bottom) { rule }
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
                .padding(12)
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
                if section == .code {
                    PRCountBadge(count: request.changes.fileCount, emphasized: selected)
                        .accessibilityLabel("\(request.changes.fileCount) changed files")
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle((selected ? chrome.foreground : chrome.mutedForeground).swiftUIColor)
            .frame(maxHeight: .infinity)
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

struct PRCountBadge: View {
    @Environment(\.chromeTheme) private var chrome
    let count: Int
    var emphasized = false

    var body: some View {
        Text(count, format: .number)
            .font(.system(size: 10, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle((emphasized ? chrome.foreground : chrome.mutedForeground).swiftUIColor)
            .padding(.horizontal, 5)
            .frame(height: 15)
            .background(chrome.prViewerSubtleFill.swiftUIColor, in: .rect(cornerRadius: 4))
    }
}

struct PRSectionHeading: View {
    @Environment(\.chromeTheme) private var chrome
    let title: LocalizedStringKey
    var count: Int?

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .frame(height: 13)
                .foregroundStyle(chrome.prViewerFaint.swiftUIColor)
            if let count {
                PRCountBadge(count: count)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// yagni: closest existing tokens until MP-01 adds these; see .tmp/coord/parity/token-requests.tsv (MP-11).
extension ChromeTheme {
    var prViewerFaint: ThemeColor { mutedForeground }
    var prViewerSecondary: ThemeColor { foreground }
    var prViewerSubtleFill: ThemeColor { raised }
}
