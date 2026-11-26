import ResonantCore
import SwiftUI

public struct PRChecksView: View {
    @Environment(\.chromeTheme) private var chrome
    private let checks: [PullRequestCheck]

    public init(
        checks: [PullRequestCheck]
    ) {
        self.checks = checks
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if checks.isEmpty {
                Text("No checks reported")
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
            ForEach(checks) { check in
                let status = presentation(for: check.state)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: check.name)
                        .foregroundStyle(chrome.foreground.swiftUIColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(status.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(status.color.swiftUIColor)
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.callout)
    }

    private func presentation(for state: PullRequestCheck.State) -> (label: LocalizedStringKey, color: ThemeColor) {
        switch state {
        case .passed: ("Passed", chrome.success)
        case .failed: ("Failed", chrome.danger)
        case .pending: ("Pending", chrome.attention)
        case .skipped: ("Skipped", chrome.mutedForeground)
        }
    }
}
