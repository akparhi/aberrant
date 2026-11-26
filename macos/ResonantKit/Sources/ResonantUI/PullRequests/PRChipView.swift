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
                HStack(spacing: 2) {
                    PRNumberLabel(state: presentation.summary.state, number: presentation.summary.ref.number)
                    checksGlyph(presentation.checks)
                    if presentation.linkedCount > 1 {
                        Text("· \(presentation.linkedCount)")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.1)
                            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                            .fixedSize()
                    }
                }
                .padding(.trailing, 1)
                .frame(height: 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(presentation.description)
            .help(presentation.description)
        }
    }

    @ViewBuilder
    private func checksGlyph(_ checks: PRChipPresentation.Checks) -> some View {
        let glyph: (String, ThemeColor)? = switch checks {
        case .failing: ("xmark.circle.fill", chrome.danger)
        case .pending: ("circle.lefthalf.filled", chrome.attention)
        case .passing: ("checkmark.circle.fill", chrome.success)
        case .none: nil
        }
        if let (name, tint) = glyph {
            Image(systemName: name)
                .resizable()
                .frame(width: 10, height: 10)
                .foregroundStyle(tint.swiftUIColor)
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
