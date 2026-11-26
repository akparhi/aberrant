import SwiftUI

public struct NotesView: View {
    public enum SaveState {
        case saved, unsaved, conflict
    }

    @Environment(\.chromeTheme) private var chrome
    @Binding private var content: String
    private let saveState: SaveState

    public init(content: Binding<String>, saveState: SaveState) {
        _content = content
        self.saveState = saveState
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("scratchpad.md").fontDesign(.monospaced)
                Spacer(minLength: 4)
                Text(saveLabel)
            }
            .font(.caption)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            TextEditor(text: $content)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Project scratchpad")
        }
        .padding(12)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private var saveLabel: String {
        switch saveState {
        case .saved: "Saved"
        case .unsaved: "Unsaved"
        case .conflict: "Conflicting changes"
        }
    }
}
