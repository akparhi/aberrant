import ResonantCore
import SwiftUI

public struct PRChipView: View {
    @Environment(\.chromeTheme) private var chrome
    private let presentation: PRChipPresentation?
    private let onSelect: (PullRequestRef) -> Void

    public init(
        requests: [PullRequest],
        onSelect: @escaping (PullRequestRef) -> Void
    ) {
        self.presentation = PRChipPresentation(requests: requests)
        self.onSelect = onSelect
    }

    public var body: some View {
        if let presentation {
            Button {
                onSelect(presentation.summary.ref)
            } label: {
                HStack(spacing: 4) {
                    PRStateIcon(state: presentation.summary.state)
                    Text("#\(presentation.summary.ref.number)")
                        .foregroundStyle(chrome.foreground.swiftUIColor)
                    switch presentation.checks {
                    case .failing:
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(chrome.danger.swiftUIColor)
                    case .pending:
                        Image(systemName: "clock.fill")
                            .foregroundStyle(chrome.attention.swiftUIColor)
                    case .passing:
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(chrome.success.swiftUIColor)
                    case .none:
                        EmptyView()
                    }
                    if presentation.linkedCount > 1 {
                        Text("· \(presentation.linkedCount)")
                            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    }
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .frame(minHeight: 24)
                .background(chrome.raised.swiftUIColor, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(presentation.description)
            .help(presentation.description)
        }
    }
}

struct PRChipPresentation {
    enum Checks {
        case failing, pending, passing, none

        init(_ checks: [PullRequestCheck]) {
            if checks.contains(where: { $0.state == .failed }) {
                self = .failing
            } else if checks.contains(where: { $0.state == .pending }) {
                self = .pending
            } else if checks.contains(where: { $0.state == .passed }) {
                self = .passing
            } else {
                self = .none
            }
        }
    }

    let summary: PullRequestSummary
    let checks: Checks
    let linkedCount: Int

    init?(requests: [PullRequest]) {
        let candidates = requests.map { (summary: $0.summary, checks: Checks($0.checks)) }
        guard let (summary, checks) = candidates.min(by: { Self.priority($0) < Self.priority($1) }) else { return nil }
        self.summary = summary
        self.checks = checks
        self.linkedCount = requests.count
    }

    var description: String {
        var text = "Pull request #\(summary.ref.number), \(summary.state.rawValue)"
        switch checks {
        case .failing: text += ", checks failing"
        case .pending: text += ", checks pending"
        case .passing: text += ", checks passing"
        case .none: break
        }
        if linkedCount > 1 { text += ", \(linkedCount) linked pull requests" }
        return text
    }

    private static func priority(_ candidate: (PullRequestSummary, Checks)) -> Int {
        switch (candidate.0.state, candidate.1) {
        case (_, .failing): 0
        case (_, .pending): 1
        case (.open, _): 2
        case (.draft, _): 3
        case (.closed, _): 4
        case (.merged, _): 5
        }
    }
}
