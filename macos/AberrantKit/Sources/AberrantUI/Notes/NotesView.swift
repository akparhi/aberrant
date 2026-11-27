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
            if saveState == .conflict {
                HStack(spacing: 6) {
                    // The mock's 11 pt icon box holds a 9 pt glyph; SF Symbols fill their point size.
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .frame(width: 11, height: 11)
                    Text("Conflicting changes")
                        .textStyle(.caption)
                }
                .foregroundStyle(chrome.attention.swiftUIColor)
                .frame(height: 18)
            }
            NotesEditor(content: $content, chrome: chrome)
                .padding(.horizontal, -NotesTextView.overhang)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(chrome.surface.swiftUIColor)
    }
}
