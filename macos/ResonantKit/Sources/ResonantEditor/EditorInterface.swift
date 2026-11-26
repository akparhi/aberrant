import ResonantCore
import SwiftUI

public struct EditorViewState: Equatable, Sendable {
    public var selection: NSRange
    public var scrollOffset: CGPoint

    public init(selection: NSRange = NSRange(location: 0, length: 0), scrollOffset: CGPoint = .zero) {
        self.selection = selection
        self.scrollOffset = scrollOffset
    }
}

public protocol EditorInterface: View {
    init(text: Binding<String>, theme: SyntaxTheme, viewState: Binding<EditorViewState>)
}
