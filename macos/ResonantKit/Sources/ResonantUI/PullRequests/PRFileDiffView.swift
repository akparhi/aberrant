import ResonantCore
import SwiftUI

public struct PRFileDiffView: View {
    private let file: PullRequestFile
    private let patch: PullRequestPatch

    public init(
        file: PullRequestFile,
        patch: PullRequestPatch
    ) {
        self.file = file
        self.patch = patch
    }

    public var body: some View {
        VStack(alignment: .leading) {
            Text(verbatim: file.path.rawValue)
            switch patch {
            case .text(let text):
                Text(verbatim: text).font(.system(.caption, design: .monospaced))
            case .unavailable(.binary):
                Text("Binary file")
            case .unavailable(.truncated):
                Text("Diff truncated")
            case .unavailable(.oversize):
                Text("Diff too large")
            }
        }
    }
}
