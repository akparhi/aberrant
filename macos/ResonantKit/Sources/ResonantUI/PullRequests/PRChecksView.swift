import ResonantCore
import SwiftUI

public struct PRChecksView: View {
    private let checks: [PullRequestCheck]

    public init(
        checks: [PullRequestCheck]
    ) {
        self.checks = checks
    }

    public var body: some View {
        VStack(alignment: .leading) {
            ForEach(checks) { check in
                Text(verbatim: check.name)
            }
        }
    }
}
