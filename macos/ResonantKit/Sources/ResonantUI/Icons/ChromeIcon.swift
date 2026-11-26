import ResonantCore
import SwiftUI

public struct ChromeIcon: View {
    public enum Kind {
        case sidebar, panel, theme, file, terminal
    }

    private let kind: Kind
    @Environment(\.chromeTheme) private var chrome

    public init(_ kind: Kind) {
        self.kind = kind
    }

    public var body: some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
    }

    private var symbol: String {
        switch kind {
        case .sidebar: SymbolAllowlist.sidebar
        case .panel: SymbolAllowlist.panel
        case .theme: SymbolAllowlist.palette
        case .file: SymbolAllowlist.file
        case .terminal: SymbolAllowlist.terminal
        }
    }
}
