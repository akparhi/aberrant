import ResonantCore
import SwiftUI

public struct FileTreeView: View {
    private let paths: [RepoPath]
    @Environment(\.chromeTheme) private var chrome

    public init(paths: [RepoPath]) {
        self.paths = paths
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(paths, id: \.self) { path in
                Label(path.rawValue, systemImage: SymbolAllowlist.file)
            }
        }
        .font(.callout)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
    }
}
