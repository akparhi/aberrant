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
        VStack(alignment: .leading, spacing: 6) {
            PRSectionHeading(title: "Checks", count: checks.count)
            if checks.isEmpty {
                Text("No checks reported")
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
            }
            ForEach(checks) { check in
                let status = presentation(for: check.state)
                HStack(spacing: 8) {
                    Image(systemName: status.symbol)
                        .font(.system(size: 10))
                        .frame(width: 10, height: 10)
                        .foregroundStyle(status.color.swiftUIColor)
                        .accessibilityHidden(true)
                    Text(verbatim: check.name)
                        .foregroundStyle(chrome.foreground.swiftUIColor)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(status.label)
                        .textStyle(.detail)
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                        .fixedSize()
                }
                .frame(height: 24)
                // The accessibility frame follows the content shape; without it the row reports only its text bounds.
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
        }
        .textStyle(.body)
    }

    private func presentation(for state: PullRequestCheck.State) -> (label: LocalizedStringKey, symbol: String, color: ThemeColor) {
        switch state {
        case .passed: ("passed", "checkmark.circle.fill", chrome.success)
        case .failed: ("failed", "xmark.circle.fill", chrome.danger)
        case .pending: ("running", "circle.lefthalf.filled", chrome.attention)
        case .skipped: ("skipped", "minus.circle.fill", chrome.faintForeground)
        }
    }
}
