import ResonantCore
import SwiftUI

public struct FileTabView<Editor: View>: View {
    private let document: DocumentSnapshot
    private let editor: Editor
    @Environment(\.chromeTheme) private var chrome

    public init(document: DocumentSnapshot, @ViewBuilder editor: () -> Editor) {
        self.document = document
        self.editor = editor()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(document.url.lastPathComponent, systemImage: SymbolAllowlist.file)
                .font(.callout.weight(.semibold))
            editor
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.background.swiftUIColor)
    }
}
