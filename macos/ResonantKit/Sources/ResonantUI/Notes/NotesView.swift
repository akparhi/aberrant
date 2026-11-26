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
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("scratchpad.md").fontDesign(.monospaced)
                Spacer(minLength: 4)
                Label(status.title, systemImage: status.icon)
                    .foregroundStyle(status.tint)
            }
            .font(.system(size: 11))
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            NotesEditor(content: $content, chrome: chrome)
        }
        .padding(12)
        .background(chrome.surface.swiftUIColor)
    }

    private var status: (title: String, icon: String, tint: Color) {
        switch saveState {
        case .saved: ("Saved", "checkmark.circle.fill", chrome.mutedForeground.swiftUIColor)
        case .unsaved: ("Unsaved", "circle.fill", chrome.mutedForeground.swiftUIColor)
        case .conflict: ("Conflicting changes", "exclamationmark.triangle.fill", chrome.attention.swiftUIColor)
        }
    }
}
