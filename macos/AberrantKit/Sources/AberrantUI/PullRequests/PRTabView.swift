import SwiftUI

/// A PR popped out into its own tab: the selected file's header across the top, the file list beside its diff.
public struct PRTabView<Header: View, Files: View, Diff: View>: View {
    private let header: Header
    private let files: Files
    private let diff: Diff
    @Environment(\.chromeTheme) private var chrome

    public init(
        @ViewBuilder header: () -> Header,
        @ViewBuilder files: () -> Files,
        @ViewBuilder diff: () -> Diff
    ) {
        self.header = header()
        self.files = files()
        self.diff = diff()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HStack(spacing: 0) {
                files
                    .frame(width: 229)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .background(chrome.surface.swiftUIColor)
                Rectangle().fill(chrome.border.swiftUIColor).frame(width: 1)
                diff
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.background.swiftUIColor)
    }
}
