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
            HStack(spacing: 6) {
                Text("scratchpad.md")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                Spacer(minLength: 4)
                // The mock's 11 pt icon box holds a 9 pt glyph; SF Symbols fill their point size.
                Image(systemName: status.icon)
                    .font(.system(size: 9))
                    .frame(width: 11, height: 11)
                    .foregroundStyle(status.tint)
                Text(status.title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(status.tint)
            }
            .frame(height: 15)
            NotesEditor(content: $content, chrome: chrome)
                .padding(.horizontal, -NotesTextView.overhang)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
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
