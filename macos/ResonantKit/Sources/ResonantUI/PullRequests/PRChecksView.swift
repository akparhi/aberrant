import ResonantCore
import SwiftUI

public struct PRChecksView: View {
    @Environment(\.chromeTheme) private var chrome
    private let checks: [PullRequestCheck]
    private let onFix: ((PullRequestCheck) -> Void)?

    /// Failed checks get a Fix button only when the host passes `onFix`.
    public init(
        checks: [PullRequestCheck],
        onFix: ((PullRequestCheck) -> Void)? = nil
    ) {
        self.checks = checks
        self.onFix = onFix
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PRSectionHeading(title: "Checks", count: checks.count)
            if checks.isEmpty {
                Text("No checks reported")
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
            }
            ForEach(checks) { check in
                row(check)
            }
        }
        .textStyle(.body)
    }

    private func row(_ check: PullRequestCheck) -> some View {
        let status = presentation(for: check.state)
        let outcome = Self.outcome(of: check)
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: status.symbol)
                    .font(.system(size: 10))
                    .frame(width: 10, height: 10)
                    .foregroundStyle(status.color.swiftUIColor)
                Text(verbatim: check.name)
                    .foregroundStyle(chrome.foreground.swiftUIColor)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: outcome)
                    .textStyle(.detail)
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
                    .fixedSize()
            }
            .frame(maxHeight: .infinity)
            // Stretches the row's accessibility frame to its full height. On the outer stack it would stretch Fix too.
            .contentShape(Rectangle())
            .accessibilityHidden(true)
            if check.state == .failed, let onFix {
                Button { onFix(check) } label: {
                    Text("Fix")
                        .textStyle(.captionAction)
                        .foregroundStyle(chrome.foreground.swiftUIColor)
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .background(chrome.raised.swiftUIColor, in: .rect(cornerRadius: 4))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Start a Claude session to fix \(check.name)")
                .accessibilityLabel("Fix \(check.name)")
            }
        }
        .frame(height: 24)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "\(check.name), \(outcome)"))
    }

    private func presentation(for state: PullRequestCheck.State) -> (symbol: String, color: ThemeColor) {
        switch state {
        case .passed: ("checkmark.circle.fill", chrome.success)
        case .failed: ("xmark.circle.fill", chrome.danger)
        case .pending: ("circle.lefthalf.filled", chrome.attention)
        case .skipped: ("minus.circle.fill", chrome.faintForeground)
        }
    }

    /// "2m 14s" for a pass and "failed after 1m 02s" for a failure, when GitHub reports both ends of the run.
    nonisolated static func outcome(of check: PullRequestCheck) -> String {
        let elapsed = check.duration.map(Self.elapsed)
        switch check.state {
        case .passed: return elapsed ?? String(localized: "passed")
        case .failed: return elapsed.map { String(localized: "failed after \($0)") } ?? String(localized: "failed")
        case .pending: return String(localized: "running")
        case .skipped: return String(localized: "skipped")
        }
    }

    nonisolated static func elapsed(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded())
        switch seconds {
        case ..<60: return "\(seconds)s"
        case ..<3_600: return "\(seconds / 60)m " + String(format: "%02ds", seconds % 60)
        default: return "\(seconds / 3_600)h " + String(format: "%02dm", seconds / 60 % 60)
        }
    }
}
